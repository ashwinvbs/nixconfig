# Harness for components/custompackages/code-server-banner.
#
# Build-time check, no VM: the banner is a shell script whose only runtime
# dependency is `tailscale`, stubbed here, so the URL selection is checked
# without a tailnet, a VPN daemon or a booted system:
#   - a named node yields https://<tailnet name>/ with the trailing DNS root
#     dot stripped
#   - the name is used at face value, whatever BackendState says
#   - a nameless status (logged out) falls back to http://<hostname>:<port>/
#   - without the https vhost the hostname URL is printed and tailscaled is
#     never consulted
#   - code-server without tailscale, and code-server switched off, install
#     nothing at all
#   - the shell init fires only for an ssh session of the service user
#   - a missing tailscale binary, or a missing config.yaml, degrades instead of
#     failing the login
#
# To execute: nix-build ./components/test/test-code-server-banner.nix

let
  nixpkgs = fetchTarball "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
  pkgs = import nixpkgs {
    config.allowUnfree = true;
    overlays = [ ];
  };
  lib = pkgs.lib;

  # Evaluate the banner module the way a host would, with stubs for the NixOS
  # options it reads. No system is built, so only the shapes the module touches
  # are declared.
  eval =
    {
      tailscale,
      nginx,
      enable ? true,
    }:
    lib.evalModules {
      specialArgs = { inherit pkgs; };
      modules = [
        ../custompackages/code-server-banner
        (
          { lib, ... }:
          {
            options.services.code-server = {
              enable = lib.mkOption {
                type = lib.types.bool;
                default = false;
              };
              user = lib.mkOption {
                type = lib.types.str;
                default = "code-server";
              };
              port = lib.mkOption {
                type = lib.types.port;
                default = 8000;
              };
            };

            options.users.users = lib.mkOption {
              type = lib.types.attrsOf (
                lib.types.submodule {
                  options.home = lib.mkOption { type = lib.types.str; };
                }
              );
              default = { };
            };

            options.services.tailscale.enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            options.services.tailscale.provisionCert.enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            options.services.nginx.enable = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };

            options.environment.systemPackages = lib.mkOption {
              type = lib.types.listOf lib.types.unspecified;
              default = [ ];
            };
            options.environment.interactiveShellInit = lib.mkOption {
              type = lib.types.lines;
              default = "";
            };
            options.networking.hostName = lib.mkOption {
              type = lib.types.str;
              default = "nixos";
            };
          }
        )
        {
          services.code-server = {
            inherit enable;
            user = "ashwin";
          };
          users.users.ashwin.home = "/home/ashwin";
          networking.hostName = "nuc";
          services.tailscale.enable = tailscale;
          services.tailscale.provisionCert.enable = tailscale;
          services.nginx.enable = nginx;
        }
      ];
    };

  bannerOf =
    evalResult:
    lib.findFirst (p: p.name == "code-server-banner")
      (throw "code-server-banner is missing from the module's environment.systemPackages")
      evalResult.config.environment.systemPackages;

  # nuc's shape: nginx serving the tailscale certificate, so an https URL.
  https = eval {
    tailscale = true;
    nginx = true;
  };

  # tailscale without the certificate front-end: the hostname URL is the only
  # one, and tailscaled is never consulted.
  loopback = eval {
    tailscale = true;
    nginx = false;
  };

  # code-server on its own: no tailnet, so no banner. The module has no option
  # of its own, so these two conditions are its whole gate.
  noTailscale = eval {
    tailscale = false;
    nginx = false;
  };

  disabled = eval {
    tailscale = true;
    nginx = false;
    enable = false;
  };

  shellInit = https.config.environment.interactiveShellInit;
in
assert lib.assertMsg (lib.hasInfix ''"$USER" = "ashwin"'' shellInit)
  "the banner must only run in the service user's shells";
assert lib.assertMsg (lib.hasInfix "code-server-banner" shellInit)
  "the shell init must call the banner";
assert lib.assertMsg (lib.hasInfix "SSH_CONNECTION" shellInit)
  "the shell init must be limited to ssh sessions";
assert lib.assertMsg (
  disabled.config.environment.systemPackages == [ ]
) "the banner must not be installed without services.code-server";
assert lib.assertMsg (
  disabled.config.environment.interactiveShellInit == ""
) "the banner must not run in any shell without services.code-server";
pkgs.runCommand "test-code-server-banner"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
      pkgs.jq
    ];
  }
  ''
    set -eu

    https_banner=${bannerOf https}/bin/code-server-banner
    loopback_banner=${bannerOf loopback}/bin/code-server-banner

    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT

    mkdir -p "$tmp/bin" "$tmp/stub"
    export STUB_DIR="$tmp/stub"
    calls=0
    text=""

    cat >"$tmp/config.yaml" <<'YAML'
    bind-addr: 127.0.0.1:8000
    auth: password
    password: deadbeefcafe
    YAML

    # Stub tailscale: reports whatever STUB_DIR/mode says, and records every
    # call so the assertions can tell a single lookup from a retry loop.
    cat >"$tmp/bin/tailscale" <<'STUB'
    #!${pkgs.bash}/bin/bash
    set -eu
    echo x >>"$STUB_DIR/calls"
    case "$(cat "$STUB_DIR/mode")" in
      named)
        printf '%s' '{"BackendState":"Running","Self":{"DNSName":"nuc.tailnet.ts.net."}}'
        ;;
      named-while-starting)
        printf '%s' '{"BackendState":"Starting","Self":{"DNSName":"nuc.tailnet.ts.net."}}'
        ;;
      nameless)
        printf '%s' '{"BackendState":"NeedsLogin","Self":null}'
        ;;
      *)
        exit 1
        ;;
    esac
    STUB
    chmod +x "$tmp/bin/tailscale"

    export PATH="$tmp/bin:$PATH"

    fail() {
      echo "FAIL: $*" >&2
      echo "--- banner output ---" >&2
      printf '%s\n' "$text" >&2
      echo "--- tailscale calls: $calls ---" >&2
      exit 1
    }

    set_mode() {
      printf '%s\n' "$1" >"$STUB_DIR/mode"
      : >"$STUB_DIR/calls"
      calls=0
    }

    count_calls() {
      wc -l <"$STUB_DIR/calls" | tr -d ' '
    }

    # 0. the shell init only fires for an ssh session of the service user
    cat >"$tmp/init.sh" <<'INIT'
    ${shellInit}
    INIT

    text=$(env -u SSH_CONNECTION USER=ashwin bash -c '. "$0"' "$tmp/init.sh")
    [ -z "$text" ] || fail "the banner must not print in a local session"

    text=$(SSH_CONNECTION="10.0.0.1 51234 10.0.0.2 22" USER=ashwin bash -c '. "$0"' "$tmp/init.sh")
    case "$text" in
      *"code-server IDE is ready"*) ;;
      *) fail "the banner must print in an ssh session" ;;
    esac

    text=$(SSH_CONNECTION="10.0.0.1 51234 10.0.0.2 22" USER=someone-else bash -c '. "$0"' "$tmp/init.sh")
    [ -z "$text" ] || fail "the banner must not print for another user"

    # 1. a named node: the tailnet name, trailing dot stripped, over https
    set_mode named
    text=$("$https_banner" "$tmp/config.yaml")
    case "$text" in
      *"URL:      https://nuc.tailnet.ts.net/"*) ;;
      *) fail "a named node should print the https tailnet URL" ;;
    esac
    case "$text" in
      *"Password: deadbeefcafe"*) ;;
      *) fail "the password should be read from config.yaml" ;;
    esac
    calls=$(count_calls)
    [ "$calls" -eq 1 ] || fail "the status should be asked once, got $calls calls"

    # 2. the name is taken at face value, whatever the backend state says
    set_mode named-while-starting
    text=$("$https_banner" "$tmp/config.yaml")
    case "$text" in
      *"URL:      https://nuc.tailnet.ts.net/"*) ;;
      *) fail "a name is used even while the backend is Starting" ;;
    esac

    # 3. no name in the status (logged out): fall back to the hostname
    set_mode nameless
    text=$("$https_banner" "$tmp/config.yaml")
    case "$text" in
      *"URL:      http://nuc:8000"*) ;;
      *) fail "a nameless status should fall back to the hostname" ;;
    esac
    calls=$(count_calls)
    [ "$calls" -eq 1 ] || fail "no name should not be retried, got $calls calls"

    # 4. without the https vhost the hostname URL is the only truth, and
    #    tailscaled is never consulted
    set_mode named
    text=$("$loopback_banner" "$tmp/config.yaml")
    case "$text" in
      *"URL:      http://nuc:8000"*) ;;
      *) fail "without nginx + certificate the hostname URL should be printed" ;;
    esac
    [ ! -s "$STUB_DIR/calls" ] || fail "the loopback banner must not consult tailscaled"

    # 5. no tailscale binary: fall back to the hostname rather than fail
    mkdir -p "$tmp/empty"
    text=$(PATH="$tmp/empty" "$https_banner" "$tmp/config.yaml")
    case "$text" in
      *"URL:      http://nuc:8000"*) ;;
      *) fail "a missing tailscale binary should fall back to the hostname" ;;
    esac

    # 6. no config.yaml yet (service not started): say so, do not crash
    text=$("$https_banner" "$tmp/absent.yaml")
    case "$text" in
      *"Password: (unavailable"*) ;;
      *) fail "a missing config.yaml should be reported, not crash" ;;
    esac

    touch "$out"
  ''

# Harness for the `audit-nix-state` command in components/custompackages/cli.
#
# Build-time check (no VM, no root): builds the real wrapper from the cli module
# and runs it against a fixture tree via --root/--sys-root. The state root and
# the "live system" root are both under the build directory, so a live path is
# simulated the way impermanence does it — a hard link (same inode) or a symlink
# resolved with `stat -L`:
#   - a fully live tree exits 0
#   - a stale subtree is reported at its topmost entry, not as every file in it
#   - --all lists the files inside it
#   - an exempt path is ignored and does not make its ancestors look stale
#   - a partly live directory reports only its stale branches
#   - a missing root and an unknown argument are usage errors (exit 2)
#
# To execute: nix-build ./components/test/test-audit-nix-state.nix

let
  nixpkgs = fetchTarball "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
  pkgs = import nixpkgs {
    config.allowUnfree = true;
    overlays = [ ];
  };
  lib = pkgs.lib;

  # Evaluate the cli module for the real wrapper. `environment.systemPackages`
  # is stubbed here because no NixOS system is being built; the packages it
  # collects are exactly the ones the module would install.
  cli = lib.evalModules {
    specialArgs = {
      inherit pkgs;
      flakeRef = "github:example/nixconfig";
    };
    modules = [
      ../custompackages/cli
      (
        { lib, ... }:
        {
          options.environment.systemPackages = lib.mkOption {
            type = lib.types.listOf lib.types.unspecified;
            default = [ ];
          };
          options.system.build.pruneGenerations = lib.mkOption {
            type = lib.types.unspecified;
          };
        }
      )
    ];
  };

  audit =
    lib.findFirst (p: p.name == "audit-nix-state")
      (throw "audit-nix-state is missing from the cli module's environment.systemPackages")
      cli.config.environment.systemPackages;
in
pkgs.runCommand "test-audit-nix-state"
  {
    nativeBuildInputs = [
      pkgs.bash
      pkgs.coreutils
    ];
  }
  ''
    set -eu

    audit_bin=${lib.getExe audit}

    tmp=$(mktemp -d)
    trap 'rm -rf "$tmp"' EXIT

    state=$tmp/state
    sys=$tmp/sys
    mkdir -p "$state" "$sys"

    text=""
    rc=0

    # run [ARGS...] - capture stdout (the script warns on stderr when not root)
    run() {
      set +e
      text=$("$audit_bin" --root "$state" --sys-root "$sys" "$@" 2>/dev/null)
      rc=$?
      set -e
    }

    fail() {
      echo "FAIL: $*" >&2
      echo "--- exit: $rc ---" >&2
      printf '%s\n' "$text" >&2
      exit 1
    }

    expect_rc() {
      [ "$rc" -eq "$1" ] || fail "expected exit $1, got $rc"
    }

    expect_in() {
      case "$text" in
        *"$1"*) ;;
        *) fail "expected output to mention: $1" ;;
      esac
    }

    expect_not_in() {
      case "$text" in
        *"$1"*) fail "output should not mention: $1" ;;
        *) ;;
      esac
    }

    # A live tree, in the two shapes impermanence uses: a hard-linked file (same
    # inode) and a symlinked directory (same inode once `stat -L` resolves it).
    mkdir -p "$state/home/ashwin/.ssh" "$sys/home/ashwin/.ssh"
    echo known >"$state/home/ashwin/.ssh/known_hosts"
    ln "$state/home/ashwin/.ssh/known_hosts" "$sys/home/ashwin/.ssh/known_hosts"
    mkdir -p "$state/home/ashwin/.config/nvim"
    echo opts >"$state/home/ashwin/.config/nvim/init.lua"
    ln -s "$state/home/ashwin/.config" "$sys/home/ashwin/.config"

    # 1. everything live
    run
    expect_rc 0
    expect_in "No stale data"

    # A live sibling keeps /var/lib off the stale frontier, so the stale entry is
    # reported at its own root rather than at /var.
    mkdir -p "$state/var/lib" "$sys/var/lib"
    echo keep >"$state/var/lib/keep"
    ln "$state/var/lib/keep" "$sys/var/lib/keep"

    # 2. a stale subtree is reported at its topmost entry only
    mkdir -p "$state/var/lib/old-service/data"
    echo payload >"$state/var/lib/old-service/data/db"
    run
    expect_rc 1
    expect_in "stale  $state/var/lib/old-service"
    expect_not_in "old-service/data"

    # 3. --all walks into it
    run --all
    expect_rc 1
    expect_in "stale  $state/var/lib/old-service/data/db"
    rm -rf "$state/var/lib/old-service"

    # 4. an exempt path is ignored, and does not make its ancestors look stale
    mkdir -p "$state/var/lib/tailscale"
    echo state >"$state/var/lib/tailscale/tailscaled.state"
    run
    expect_rc 0
    expect_not_in "tailscale"
    expect_in "known-exempt"
    rm -rf "$state/var/lib/tailscale"

    # 5. a partly live directory reports only its stale branch
    mkdir -p "$state/opt/app" "$sys/opt/app"
    echo keep >"$state/opt/app/keep"
    ln "$state/opt/app/keep" "$sys/opt/app/keep"
    echo drop >"$state/opt/app/drop"
    run
    expect_rc 1
    expect_in "stale  $state/opt/app/drop"
    expect_not_in "stale  $state/opt/app"$'\n'
    rm -rf "$state/opt" "$sys/opt"

    # 6. usage errors
    set +e
    "$audit_bin" --root "$tmp/absent" >/dev/null 2>&1
    rc=$?
    set -e
    expect_rc 2

    set +e
    "$audit_bin" --bogus >/dev/null 2>&1
    rc=$?
    set -e
    expect_rc 2

    set +e
    text=$("$audit_bin" --help 2>/dev/null)
    rc=$?
    set -e
    expect_rc 0
    expect_in "Usage: audit-nix-state"

    touch "$out"
  ''

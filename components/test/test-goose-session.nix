# Harness for the `goose-session` wrapper in components/custompackages/cli.
#
# Runs the real wrapper against a stub `goose` that keeps a session list in a
# temp directory, so the wrapper's contract is checked without a session
# database, a model provider, or a VM:
#   - the name comes from the physical path of the working directory, so a
#     symlink to a directory maps to the same session and a different directory
#     to a different one
#   - an unknown name is created with --name
#   - a known name is resumed with --resume --name --history, so the previous
#     messages are shown
#
# To execute: nix-build ./components/test/test-goose-session.nix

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
      ({ lib, ... }: {
        options.environment.systemPackages = lib.mkOption {
          type = lib.types.listOf lib.types.unspecified;
          default = [ ];
        };
        options.system.build.pruneGenerations = lib.mkOption {
          type = lib.types.unspecified;
        };
      })
    ];
  };

  goose-session =
    lib.findFirst (p: p.name == "goose-session")
      (throw "goose-session is missing from the cli module's environment.systemPackages")
      cli.config.environment.systemPackages;
in
pkgs.runCommand "test-goose-session"
  {
    nativeBuildInputs = [
      goose-session
      pkgs.bash
      pkgs.coreutils
      pkgs.jq
    ];
  }
  ''
      set -eu

      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      mkdir -p "$tmp/bin" "$tmp/work" "$tmp/other"
      ln -s "$tmp/work" "$tmp/link"
      echo '[]' > "$tmp/sessions.json"
      : > "$tmp/calls"

      # Stub goose: `session list` prints the session list, a create appends its
      # name to it, a resume leaves it alone. Both record the request, which is what
      # the assertions read.
      cat > "$tmp/bin/goose" <<'STUB'
    #!${pkgs.bash}/bin/bash
    set -eu
    case "$1 $2" in
      "session list")
        cat "$STUB_DIR/sessions.json"
        ;;
      "session --name")
        jq --arg n "$3" '. + [{ name: $n }]' "$STUB_DIR/sessions.json" > "$STUB_DIR/new.json"
        mv "$STUB_DIR/new.json" "$STUB_DIR/sessions.json"
        echo "create $*" >> "$STUB_DIR/calls"
        ;;
      "session --resume")
        echo "resume $*" >> "$STUB_DIR/calls"
        ;;
      *)
        echo "stub goose: unexpected arguments: $*" >&2
        exit 2
        ;;
    esac
    STUB
      chmod +x "$tmp/bin/goose"

      export STUB_DIR="$tmp"
      export PATH="$tmp/bin:$PATH"

      name_of() {
        printf '%s-%s' "$(basename "$1")" "$(printf '%s' "$1" | sha256sum | cut -c1-12)"
      }

      work_name=$(name_of "$(realpath "$tmp/work")")
      other_name=$(name_of "$(realpath "$tmp/other")")

      fail() {
        echo "FAIL: $*" >&2
        echo "calls: $(cat "$tmp/calls")" >&2
        exit 1
      }

      [ "$work_name" != "$other_name" ] || fail "two directories hashed to the same name"

      # 1. first use in a directory creates the session under the derived name
      ( cd "$tmp/work" && goose-session )
      [ "$(cat "$tmp/calls")" = "create session --name $work_name" ] || fail "first run should create $work_name"

      # 2. the same directory again resumes that session
      ( cd "$tmp/work" && goose-session )
      [ "$(sed -n 2p "$tmp/calls")" = "resume session --resume --name $work_name --history" ] \
      || fail "second run should resume $work_name with its history"

      # 3. a symlink to that directory is the same directory
      ( cd "$tmp/link" && goose-session )
      [ "$(sed -n 3p "$tmp/calls")" = "resume session --resume --name $work_name --history" ] \
      || fail "symlinked path should resume $work_name with its history"

      # 4. another directory gets its own session
      ( cd "$tmp/other" && goose-session )
      [ "$(sed -n 4p "$tmp/calls")" = "create session --name $other_name" ] || fail "other directory should create $other_name"

      # 5. exactly those four calls, nothing extra
      [ "$(wc -l < "$tmp/calls")" -eq 4 ] || fail "expected 4 goose calls"

      touch $out
  ''

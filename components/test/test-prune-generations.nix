# Harness for the `prune-generations` command in components/custompackages/cli.
#
# Build-time check (no VM, no root): builds the real wrapper from the cli module
# and runs it against a fixture profile in the build directory, where the booted
# and current systems are plain directories. nix-env wants a writable state
# directory, so NIX_STATE_DIR/NIX_LOG_DIR point into the build tree.
#
# Asserts:
#   - default n (3): three generations are left alone, four drop exactly the
#     oldest deletable one, five drop two, and the booted and current
#     generations are never deleted wherever they sit
#   - no link for the booted system: nothing is deleted (that is the state in
#     which pruning would remove the only generation that must stay)
#   - n=1 with the booted and current generations differing: the floor wins and
#     two are kept
#   - n=1 with booted == current: prunes down to that one generation
#   - a non-numeric, zero, repeated or unknown argument is a usage error (exit 2)
#
# To execute: nix-build ./components/test/test-prune-generations.nix

let
  nixpkgs = fetchTarball "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
  pkgs = import nixpkgs {
    config.allowUnfree = true;
    overlays = [ ];
  };
  lib = pkgs.lib;

  # The real wrapper, from the real module. `environment.systemPackages` and
  # `system.build.pruneGenerations` are stubbed because no NixOS system is being
  # built here.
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
in
pkgs.runCommand "test-prune-generations"
  {
    nativeBuildInputs = [
      cli.config.system.build.pruneGenerations
      pkgs.coreutils
      pkgs.findutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.nix
    ];
  }
  ''
    set -eu
    export NIX_STATE_DIR="$TMPDIR/state" NIX_LOG_DIR="$TMPDIR/log"
    mkdir -p "$NIX_STATE_DIR" "$NIX_LOG_DIR"

    # fixture <count> <booted> <current>: generations 1..count under
    # $TMPDIR/prof, one directory each, with `booted` and `current` pointing at
    # the named ones. <booted> = 0 stands for a booted system with no link.
    fixture() {
      count=$1 booted=$2 current=$3
      rm -rf "$TMPDIR/prof"
      mkdir -p "$TMPDIR/prof"
      i=1
      while [ "$i" -le "$count" ]; do
        mkdir -p "$TMPDIR/prof/g$i"
        ln -s "$TMPDIR/prof/g$i" "$TMPDIR/prof/system-$i-link"
        i=$((i + 1))
      done
      if [ "$booted" = 0 ]; then
        mkdir -p "$TMPDIR/prof/orphan"
        ln -s "$TMPDIR/prof/orphan" "$TMPDIR/prof/booted"
      else
        ln -s "$TMPDIR/prof/g$booted" "$TMPDIR/prof/booted"
      fi
      ln -s "$TMPDIR/prof/g$current" "$TMPDIR/prof/current"
    }

    # prune [args...]: the wrapper, pointed at the fixture
    prune() {
      prune-generations \
        --profile "$TMPDIR/prof/system" \
        --booted "$TMPDIR/prof/booted" \
        --current "$TMPDIR/prof/current" \
        "$@"
    }

    # generations still linked, ascending
    gens() {
      find "$TMPDIR/prof" -maxdepth 1 -name 'system-*-link' -printf '%f\n' |
        sed 's/^system-//; s/-link$//' | sort -n | tr '\n' ' '
    }

    # expect <expected generation list>
    expect() {
      got=$(gens)
      if [ "$got" != "$1" ]; then
        echo "FAIL: expected '$1', got '$got'" >&2
        exit 1
      fi
    }

    fixture 3 1 3
    prune
    expect "1 2 3 "

    fixture 4 1 4
    prune
    expect "1 3 4 "

    fixture 5 1 5
    prune
    expect "1 4 5 "

    # The booted generation is not the oldest: the oldest deletable one goes.
    fixture 4 2 4
    prune
    expect "2 3 4 "

    # Booted and current are the same generation.
    fixture 4 4 4
    prune
    expect "2 3 4 "

    # No link for the booted system: prune nothing.
    fixture 4 0 4
    prune
    expect "1 2 3 4 "

    # n=1 cannot go below the booted + current pair when they differ.
    fixture 4 1 4
    prune 1
    expect "1 4 "

    # n=1 with booted == current prunes down to that one.
    fixture 3 3 3
    prune 1
    expect "3 "

    # Usage errors: non-numeric, zero, repeated, and unknown options.
    for args in "x" "0" "1 2" "--bogus"; do
      rc=0
      # shellcheck disable=SC2086 # the cases are deliberately word-split
      prune $args >/dev/null 2>&1 || rc=$?
      if [ "$rc" != 2 ]; then
        echo "FAIL: expected exit 2 for '$args', got $rc" >&2
        exit 1
      fi
    done

    echo "all prune-generations checks passed" > $out
  ''

{
  config,
  flakeRef,
  pkgs,
  ...
}:
let
  # Free the ESP slot the next generation needs before building it: keep the
  # profile at three generations (the default), so the upgrade's own makes the
  # fourth that lzbt has room for. The path options exist only for the harness.
  # Exposed as system.build.pruneGenerations so the auto-upgrade unit runs the
  # same script before its own upgrade.
  prune-generations = pkgs.writeShellApplication {
    name = "prune-generations";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.nix
    ];
    text = builtins.readFile ./prune-generations.sh;
  };

  # Upgrade script. The system is defined by flake.nix; --refresh re-fetches the
  # repo so new commits land, but the inputs stay at flake.lock. The prune runs
  # first, so the new generation still fits the four slots lzbt has.
  nixos-update = pkgs.writeShellApplication {
    name = "nixos-update";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.nixos-rebuild
      prune-generations
    ];
    text = ''
      prune-generations
      exec nixos-rebuild boot --refresh --flake "${flakeRef}#$(uname -n)"
    '';
  };

  # Audit the impermanence state root for data whose persistence rule no longer
  # exists (a removed fileSystems entry, a disabled service, a renamed path).
  # Exit 1 means stale data was found, so it can gate a maintenance script;
  # --root/--sys-root make it usable against an offline mount, and against the
  # fixture tree in components/test/test-audit-nix-state.nix.
  audit-nix-state = pkgs.writeShellApplication {
    name = "audit-nix-state";
    # The script treats a failing `stat` as data, so errexit would change its
    # meaning; it manages its own `set -uo pipefail`.
    bashOptions = [
      "nounset"
      "pipefail"
    ];
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnused
    ];
    text = builtins.readFile ./audit-nix-state.sh;
  };

  # Other utility scripts
  reboot-to-firmware = pkgs.writeShellApplication {
    name = "reboot-to-firmware";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      systemctl reboot --firmware-setup
    '';
  };

  debug-kernel-interrupts = pkgs.writeShellApplication {
    name = "debug-kernel-interrupts";
    runtimeInputs = [
      pkgs.procps
      pkgs.coreutils
    ];
    text = ''
      watch -n0.1 -d --no-title cat /proc/interrupts
    '';
  };

  # SSH utilities
  ssh-forward = pkgs.writeShellApplication {
    name = "ssh-forward";
    runtimeInputs = [ pkgs.openssh ];
    text = ''
      if [ "$#" -lt 2 ]; then
        echo "Usage: ssh-forward <host> <port>" >&2
        exit 1
      fi
      exec ssh -NL "$2:localhost:$2" "$1"
    '';
  };

  ssh-keepalive = pkgs.writeShellApplication {
    name = "ssh-keepalive";
    runtimeInputs = [ pkgs.openssh ];
    text = ''
      if [ "$#" -lt 1 ]; then
        echo "Usage: ssh-keepalive <host>" >&2
        exit 1
      fi
      exec ssh -t "$1" "systemd-inhibit --why='Remote SSH session' --what='sleep:idle' bash"
    '';
  };

  fw-setchargelimit = pkgs.writeShellApplication {
    name = "fw-setchargelimit";
    runtimeInputs = [ pkgs.fw-ectool ];
    text = ''
      LIMIT="''${1:-100}"

      # Validate that the argument is an integer between 40 and 100
      if ! [[ "$LIMIT" =~ ^[0-9]+$ ]] || [ "$LIMIT" -lt 40 ] || [ "$LIMIT" -gt 100 ]; then
        echo "Error: Charge limit must be an integer between 40 and 100." >&2
        exit 1
      fi

      echo "Setting battery charge limit to ''${LIMIT}%..."
      sudo ectool fwchargelimit "$LIMIT"
    '';
  };

  # One goose session per directory: resumes the session named after the
  # directory's physical path, or creates it on first use.
  goose-session = pkgs.writeShellApplication {
    name = "goose-session";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    text = builtins.readFile ./goose-session.sh;
  };

  # Script to spin up a quick vm based on config passed in args
  buildvm = pkgs.writeShellApplication {
    name = "buildvm";
    runtimeInputs = [ ];
    text = builtins.readFile ./buildvm.sh;
  };
in
{
  config.system.build.pruneGenerations = prune-generations;

  config.environment.systemPackages = with pkgs; [
    nixos-update
    audit-nix-state
    debug-kernel-interrupts
    fw-setchargelimit
    goose-session
    reboot-to-firmware
    prune-generations
    ssh-forward
    ssh-keepalive
    buildvm
  ];
}

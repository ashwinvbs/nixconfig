{
  config,
  flakeRef,
  pkgs,
  ...
}:
let
  # Upgrade script. The system is defined by flake.nix; --refresh re-resolves
  # the flake inputs (nixpkgs + the channel tarball) to their current revs.
  nixos-update = pkgs.writeShellApplication {
    name = "nixos-update";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.nixos-rebuild
    ];
    text = ''
      exec nixos-rebuild boot --refresh --flake "${flakeRef}#$(uname -n)"
    '';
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
  test-nixconfig = pkgs.writeShellApplication {
    name = "test-nixconfig";
    runtimeInputs = [ ];
    text = builtins.readFile ./test-nixconfig.sh;
  };
in
{
  config.environment.systemPackages = with pkgs; [
    nixos-update
    debug-kernel-interrupts
    fw-setchargelimit
    goose-session
    reboot-to-firmware
    ssh-forward
    ssh-keepalive
    test-nixconfig
  ];
}

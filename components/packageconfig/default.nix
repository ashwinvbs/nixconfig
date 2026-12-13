{
  lib,
  ...
}:

{
  options.installconfig.impermanence = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable impermanence";
    };
    retainLogs = lib.mkEnableOption "Retain logs over reboots";
  };

  imports = [
    ./autoupgrade.nix
    ./bash.nix
    ./chromium.nix
    ./code-server.nix
    ./devtools.nix
    ./firefox.nix
    ./git.nix
    ./gnome.nix
    ./initrd-ssh.nix
    ./libvirt.nix
    ./misc-impermanence.nix
    ./nginx.nix
    ./nix.nix
    ./ollama.nix
    ./openssh.nix
    ./sudo.nix
    ./tailscale.nix
    ./tmux.nix
    ./tzupdate.nix
    ./virtual-camera.nix
    ./waydroid.nix
  ];
}

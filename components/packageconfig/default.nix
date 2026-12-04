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
    ./audio_sink.nix
    ./autoupgrade.nix
    ./bash.nix
    ./chromium.nix
    ./code_server.nix
    ./devtools.nix
    ./firefox.nix
    ./git.nix
    ./gnome.nix
    ./initrd_ssh.nix
    ./libvirt.nix
    ./misc_impermanence.nix
    ./nginx.nix
    ./nix.nix
    ./ollama.nix
    ./openssh.nix
    ./sudo.nix
    ./tailscale.nix
    ./tmux.nix
    ./tzupdate.nix
    ./virtual_camera.nix
    ./waydroid.nix
  ];
}

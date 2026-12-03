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
    "${
      # TODO(flake): replace with the `impermanence` flake input (nixosModules.impermanence)
      # and delete this fetchTarball when the flake refactor reaches the tests/modules stage.
      builtins.fetchTarball {
        url = "https://github.com/nix-community/impermanence/archive/fa627f4c8b8e92f58f58a73d99ee4e1304e64eb2.tar.gz";
        sha256 = "0d5kqn1ymwwgwxf79vxvy7ywvnpc35ys5wzicgwjw2mrc5fxwi5k";
      }
    }/nixos.nix"

    ./audio_sink.nix
    ./autoupgrade.nix
    ./bash.nix
    ./chromium.nix
    ./coder.nix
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

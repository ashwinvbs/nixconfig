# Build with following command
# nix-build '<nixpkgs/nixos>' -A config.system.build.isoImage -I nixos-config=installer-image.nix
{
  lib,
  pkgs,
  ...
}:
let
  # The install flow lives in setupnixos.sh; this only wires up its runtime
  # dependencies (writeShellApplication also runs shellcheck on it).
  setupnixos-script = pkgs.writeShellApplication {
    name = "setupnixos";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.disko
      pkgs.mkpasswd
      pkgs.nix
      pkgs.nixos-install-tools
      pkgs.sbctl
    ];
    text = builtins.readFile ./setupnixos.sh;
  };
in
{
  imports = [
    <nixpkgs/nixos/modules/installer/cd-dvd/installation-cd-graphical-gnome.nix>

    # Provide an initial copy of the NixOS channel so that the user
    # doesn't need to run "nix-channel --update" first.
    <nixpkgs/nixos/modules/installer/cd-dvd/channel.nix>
  ];

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = lib.mkForce "no";
    };
  };

  # Allow ssh login for user nixos
  users.users.nixos.openssh.authorizedKeys.keys = [
    "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIO4lFenwqE4JN51v/7H6wB/QUtiSKbC52rMEjT/zWu5+AAAACHNzaDpja2V5"
  ];

  environment.systemPackages = [
    pkgs.disko
    pkgs.sbctl
    setupnixos-script
    # Same alias as on the installed system: after setupnixos the remaining
    # steps are in firmware.
    (pkgs.writeShellScriptBin "reboot-to-firmware" "systemctl reboot --firmware-setup")
  ];
}

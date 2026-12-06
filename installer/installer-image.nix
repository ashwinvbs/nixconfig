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
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDBovRDhgavqQPYZYMg70tBP3Ibs1o2qSHSAgz4nW89BQwaosDYvmSK0QvT+J8hDVyvIXyaaHMzHONGavMDLVPhUwe1xt6XzrrFNfpZmquLyP9xMRZkxca/c1ZQpD3pL+n7yvY8DMn+6o6B3LPkwYZqbxPlernS1BYQjQbVBMFrkbMzFtacc+GM+fwku2BueOQuNMlrAKdQBTuDLaMlUQyws0CI9PgbB2NSzsmWWohz/r2nWYZmtVAYAjjdRDuoWgL+sUrCQiiDawctHVNHFfkHK1stY3ywD6FOxnm0tvdX8J0ojdCGZdC/LxdxAfdpbN7VmBM9Gw+uyg/ha6LAXaMFEENTYE6JgaWROJNIULHFq2184lSH0P5MVltcywRSvblZZ1vzVwMFrt5HCrJpRa+ROP/HnSUjzN1BmfJMepEAPQTiXSzRQgo0ymX14Oft95w5m+Q5dV0uhuXtSO6ao66EAXcqgSMChUuqqX7MBIu9xxErezfRgesTJOgvRJrtvUk="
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

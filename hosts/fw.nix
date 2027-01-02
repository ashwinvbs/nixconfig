{
  vpnwrapPkgs,
  ...
}:

{
  installconfig = {
    hardware = {
      cpu = "intel";
      gpu = [ "intel" ];
      disk.id = "e8238fa6bf530001001b448b41b77262";
    };
    workstationComponents = true;
    enableVirtualCamera = true;
  };

  # From https://github.com/NixOS/nixos-hardware/blob/master/framework/12th-gen-intel/default.nix
  boot.kernelParams = [ "nvme.noacpi=1" ];
  services.udev.extraRules = ''
    SUBSYSTEM=="pci", ATTR{vendor}=="0x8086", ATTR{device}=="0xa0e0", ATTR{power/control}="on"
  '';
  hardware.acpilight.enable = true;

  # vpnwrap runs a command in a namespace that only routes through the
  # provisioner; the package ships only the pia provider. The credential is not
  # managed by this repo — see the comment in hosts/nuc.nix for its path and
  # mode (/nix/secrets/vpn-provisioner/pia, root:root 0400).
  environment.systemPackages = [ vpnwrapPkgs.vpnwrap ];

  services.vpnwrap.provisioner = {
    enable = true;
    secretsDirectory = "/nix/secrets/vpn-provisioner";
    providers.pia.enable = true;
  };
}

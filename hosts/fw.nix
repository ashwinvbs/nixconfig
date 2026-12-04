{ ... }:

{
  installconfig = {
    hardware = {
      cpu = "intel";
      gpu = [ "intel" ];
      disk = {
        id = "e8238fa6bf530001001b448b41b77262";
        systemluks = true;
      };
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
}

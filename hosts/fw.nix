{ config, lib, ... }:

{
  config = lib.mkIf (config.networking.hostName == "fw") {
    installconfig = {
      hardware = {
        cpu = "intel";
        gpu = [ "intel" ];
      };
      workstationComponents = true;
    };

    # TODO: populate with the eui number from `ls /dev/disk/by-id | grep eui`
    # on fw. Until then all partition config is disabled.
    # installconfig.hardware.disk = {
    #   id = null;
    #   systemluks = true;
    # };

    # From https://github.com/NixOS/nixos-hardware/blob/master/framework/12th-gen-intel/default.nix
    boot.kernelParams = [ "nvme.noacpi=1" ];
    services.udev.extraRules = ''
      SUBSYSTEM=="pci", ATTR{vendor}=="0x8086", ATTR{device}=="0xa0e0", ATTR{power/control}="on"
    '';
    hardware.acpilight.enable = true;
  };
}

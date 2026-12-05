{
  config,
  modulesPath,
  ...
}:

{
  imports = [
    ./cpu.nix
    ./disk.nix
    ./gpu.nix
    ./hostplatform.nix
    ./lanzaboote.nix
    ./print_and_scan.nix

    (modulesPath + "/installer/scan/not-detected.nix")
  ];

  config = {
    # Add usb storage support during boot time, allows mounting usb devices.
    boot.initrd.availableKernelModules = [ "usb_storage" ];

    services = {
      # Firmware management service
      fwupd.enable = true;

      # SSD management service
      fstrim.enable = true;
    };
  };
}

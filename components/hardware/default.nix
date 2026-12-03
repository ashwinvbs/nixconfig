{
  config,
  ...
}:

{
  imports = [
    ./cpu.nix
    ./disk.nix
    ./gpu.nix
    ./hostplatform.nix
    ./print_and_scan.nix
  ];

  config = {
    services = {
      # Firmware management service
      fwupd.enable = true;

      # SSD management service
      fstrim.enable = true;
    };
  };
}

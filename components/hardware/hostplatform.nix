{
  config,
  lib,
  pkgs,
  ...
}:

{
  config = lib.mkMerge [
    (lib.mkIf pkgs.stdenv.hostPlatform.isEfi {
      # EFI variable access, needed for the boot loader to register itself.
      # The loader itself is configured in lanzaboote.nix.
      boot.loader.efi.canTouchEfiVariables = true;
    })

    (lib.mkIf pkgs.stdenv.hostPlatform.isx86_64 {
      # Cross-emulate aarch64-linux through binfmt/qemu-user
      boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
    })
  ];
}

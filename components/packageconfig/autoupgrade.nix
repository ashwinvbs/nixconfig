{
  config,
  flakeRef,
  lib,
  ...
}:

{
  config.system.autoUpgrade = lib.mkMerge [
    ({
      randomizedDelaySec = "30min";
      dates = "daily";

      # Follow the repo's default branch. nixos-rebuild honours flake.lock, and
      # the module already passes --refresh for flakes, which re-resolves the
      # inputs (nixpkgs + the channel tarball) to their current revs.
      flake = "${flakeRef}#${config.networking.hostName}";

      # --upgrade updates root's nixos channel; the flake inputs are refreshed
      # instead, so leave it off.
      upgrade = false;
    })

    (lib.mkIf config.installconfig.workstationComponents {
      operation = "boot";
    })

    (lib.mkIf (!config.installconfig.workstationComponents) {
      allowReboot = true;
      rebootWindow = {
        lower = "01:00";
        upper = "03:00";
      };
    })
  ];
}

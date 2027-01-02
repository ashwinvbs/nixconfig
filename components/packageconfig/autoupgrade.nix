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

      # Follow the repo's default branch. --refresh (added by the module for
      # flakes) only zeroes Nix's download caches: the repo is re-fetched, so
      # new commits land, but flake.lock still decides the inputs and the
      # package versions move only when it is bumped and pushed.
      flake = "${flakeRef}#${config.networking.hostName}";

      # --upgrade updates root's nixos channel, which the flake does not read;
      # leave it off.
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

  # The new generation needs one of lzbt's four ESP slots, so free the oldest
  # generation that is neither booted nor current before building it. Never the
  # booted one: its UKI is what the pcrlock policy is built from.
  config.systemd.services.nixos-upgrade = {
    path = [ config.system.build.pruneGenerations ];
    preStart = "prune-generations";
  };
}

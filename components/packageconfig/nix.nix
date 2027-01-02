{
  config,
  ...
}:

{
  config = {
    programs.command-not-found.enable = true;
    environment.sessionVariables = {
      # Make running non installed commands interactive and painless
      NIX_AUTO_RUN = 1;
      NIX_AUTO_RUN_INTERACTIVE = 1;
    };

    nix = {
      ## Cleanup operations
      # Specify size constraints for nix store in terms of main partition free space
      # Free upto 4G when free space falls below 1G
      extraOptions = ''
        min-free = ${toString (1 * 1024 * 1024 * 1024)}
        max-free = ${toString (4 * 1024 * 1024 * 1024)}
      '';

      # Collect garbage only; generations are never pruned here, so `options`
      # keeps its default (no `--delete-older-than`). An age-based prune deleted
      # the *booted* generation's link (it only protects the current one), which
      # silently disabled lanzaboote's protection of the booted UKI and wedged
      # every following upgrade. Generations are pruned by the upgrade itself —
      # `prune-generations`, which knows which one must stay.
      gc = {
        automatic = true;
        dates = "daily";
      };

      # Enable flakes system-wide
      settings.experimental-features = [
        "nix-command"
        "flakes"
      ];
    };
  };
}

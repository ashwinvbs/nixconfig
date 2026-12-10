{
  config,
  lib,
  ...
}:

{
  # Persist the tailscale daemon's own state. This is independent of
  # certificate provisioning, which is a separate package in
  # components/custompackages/tailscale_cert.nix.
  config = lib.mkIf (config.installconfig.impermanence.enable && config.services.tailscale.enable) {
    # https://forum.tailscale.com/t/persist-your-tailscale-darlings/904/4
    systemd.services.tailscaled.serviceConfig.BindPaths =
      "/nix/state/var/lib/tailscale:/var/lib/tailscale";

    # Ensure that /nix/state/var/lib/tailscale exists.
    systemd.tmpfiles.rules = [ "d /nix/state/var/lib/tailscale 0700 root root" ];
  };
}

{
  config,
  lib,
  ...
}:
{
  config = lib.mkMerge [
    ({
      services.nginx = {
        # Enable recommended security settings
        recommendedTlsSettings = true;
      };
    })

    (lib.mkIf
      (
        config.services.tailscale.enable
        && config.services.tailscale.provisionCert.enable
        && config.services.nginx.enable
      )
      {
        # Nginx reads the cert/key from the persisted path; this group carries
        # read access to the private key (0640 root:tailscalecert).
        users.users.nginx.extraGroups = [ "tailscalecert" ];

        # Deliberately no requires/after on tailscale-cert-sync.service:
        #   - a failed cert fetch must not keep nginx down; nginx starts on its
        #     own and fails on its own when the certs are missing;
        #   - the cert-sync oneshot runs `systemctl reload-or-restart nginx`
        #     from its own ExecStart, which would deadlock against an
        #     `After=tailscale-cert-sync.service` ordering edge.
      }
    )
  ];
}

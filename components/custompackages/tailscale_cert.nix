{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Script to check certificate age and request a new one via tailscale cert
  fetchTailscaleCert = pkgs.writeShellScript "fetch-tailscale-cert" ''
    set -euo pipefail

    CERT="${config.services.tailscale.provisionCert.path}/tailscale.crt"
    KEY="${config.services.tailscale.provisionCert.path}/tailscale.key"
    RENEW=0

    # Ensure target directory exist
    mkdir -p "${config.services.tailscale.provisionCert.path}"

    if [ ! -f "$CERT" ] || [ ! -f "$KEY" ]; then
      echo "Certificates missing. Acquisition required."
      RENEW=1
    else
      # Calculate age of certificate in days
      START_DATE=$(${pkgs.openssl}/bin/openssl x509 -in "$CERT" -noout -startdate | ${pkgs.coreutils}/bin/cut -d= -f2)
      START_EPOCH=$(${pkgs.coreutils}/bin/date -d "$START_DATE" +%s)
      NOW_EPOCH=$(${pkgs.coreutils}/bin/date +%s)
      AGE_DAYS=$(( (NOW_EPOCH - START_EPOCH) / 86400 ))

      echo "Current certificate age: $AGE_DAYS days."
      if [ "$AGE_DAYS" -gt 30 ]; then
        echo "Certificate is older than 30 days. Renewal required."
        RENEW=1
      fi
    fi

    if [ "$RENEW" -eq 1 ]; then
      echo "Resolving local Tailscale FQDN..."

      # Extract FQDN (e.g., "host.tailnet.ts.net.") and strip the trailing dot
      TS_BIN="${config.services.tailscale.package}/bin/tailscale"
      FQDN=$($TS_BIN status --json | ${pkgs.jq}/bin/jq -r '.Self.DNSName' | sed "s/\.$//")

      if [ -z "$FQDN" ] || [ "$FQDN" = "null" ]; then
        echo "ERROR: Could not resolve Tailscale FQDN. Is tailscaled running and authenticated?" >&2
        exit 1
      fi

      echo "Requesting certificate for $FQDN..."
      if $TS_BIN cert \
        --cert-file "$CERT" \
        --key-file "$KEY" \
        "$FQDN"; then
        
        echo "Successfully updated certificates."

        # Set permissions so nginx group can read the private key
        ${pkgs.coreutils}/bin/chmod 0644 "$CERT"
        ${pkgs.coreutils}/bin/chmod 0640 "$KEY"
        ${pkgs.coreutils}/bin/chown root:tailscalecert "$KEY"
      else
        echo "ERROR: 'tailscale cert' failed." >&2
        exit 1
      fi
    else
      echo "Certificates are valid and up to date."
    fi
  '';

  certPath = "${config.services.tailscale.provisionCert.path}/tailscale.crt";
  keyPath = "${config.services.tailscale.provisionCert.path}/tailscale.key";
in
{
  options.services.tailscale.provisionCert = {
    enable = lib.mkEnableOption "Enable certificate provisioning. Note that HTTPS Certificats have to be enabled in the Tailscale console first.";
    path = lib.mkOption {
      type = lib.types.str;
      default = "/etc/ssl/tailscale";
      description = "The path where the provisioned tailscale key and cert files are stored.";
    };
  };

  # Everything below exists to provision a certificate and let consumers serve
  # it, so it all hangs off the same gate.
  config =
    lib.mkIf (config.services.tailscale.enable && config.services.tailscale.provisionCert.enable)
      (
        lib.mkMerge [
          {
            # Utility group for controlling read access to tailscale certificates.
            users.groups.tailscalecert = { };

            systemd.services.tailscale-cert-sync = {
              description = "Check and fetch Tailscale SSL certificates";

              # 1. Wait for Tailscale network daemon and online connectivity
              after = [
                "network-online.target"
                "tailscaled.service"
              ];
              wants = [
                "network-online.target"
                "tailscaled.service"
              ];
              wantedBy = [ "multi-user.target" ];

              serviceConfig = {
                Type = "oneshot";
                ExecStart = "${fetchTailscaleCert}";
              };
            };

            systemd.timers.tailscale-cert-sync = {
              wantedBy = [ "timers.target" ];
              timerConfig = {
                OnBootSec = "10m";
                OnUnitActiveSec = "10d";
                Unit = "tailscale-cert-sync.service";
              };
            };
          }

          (lib.mkIf config.installconfig.impermanence.enable {
            # Certificates live on the persistent volume: impermanence can only
            # bind-mount a single file, and the sync unit rewrites both files.
            services.tailscale.provisionCert.path = lib.mkDefault "/nix/managed-state/etc/ssl/tailscale";
          })

          # Dependent wiring: anything serving the provisioned certificate needs the
          # nginx workers to be able to read the key, and nginx must not start before
          # the sync unit has written it.
          (lib.mkIf config.services.nginx.enable {
            # Add service users to the tailscalecert group
            users.users.nginx.extraGroups = [ "tailscalecert" ];

            # Ensure Nginx depends strictly on the cert sync service
            systemd.services.nginx = {
              after = [ "tailscale-cert-sync.service" ];
              requires = [ "tailscale-cert-sync.service" ];
            };
          })

          # TODO: Refactor the following. The current logic is, if nginx, code-server or ollama, tailscale
          # and tailscale cert are enabled, then implicitly expose the service to tailscale network.
          # The logic should rather be - if code-server or ollama has to be made available over tailscale,
          # then the service, nginx, tailscale and tailscale cert have to be enabled.
          (lib.mkIf (config.services.nginx.enable && config.services.code-server.enable) {
            services.nginx = {
              virtualHosts."code-server-proxy" = {
                listen = [
                  {
                    # TODO: bind only to tailscale nic
                    addr = "0.0.0.0";
                    port = 443;
                    ssl = true;
                  }
                ];

                onlySSL = true;
                sslCertificate = certPath;
                sslCertificateKey = keyPath;

                # Route incoming 443 requests to localhost:8000
                locations."/" = {
                  proxyPass = "http://127.0.0.1:8000";
                  proxyWebsockets = true;
                  recommendedProxySettings = true;
                };
              };
            };
          })

          (lib.mkIf (config.services.nginx.enable && config.services.ollama.enable) {
            services.nginx = {
              virtualHosts."ollama-proxy" = {
                # Listen on port 11433 with SSL enabled
                listen = [
                  {
                    # TODO: bind only to tailscale nic
                    addr = "0.0.0.0";
                    port = 11433;
                    ssl = true;
                  }
                ];

                onlySSL = true;
                sslCertificate = certPath;
                sslCertificateKey = keyPath;

                # Route incoming 11433 requests to localhost:11434
                locations."/" = {
                  proxyPass = "http://127.0.0.1:11434";
                  proxyWebsockets = true;
                  extraConfig = ''
                    proxy_set_header Host localhost:11434;
                  '';
                };
              };
            };
          })
        ]
      );
}

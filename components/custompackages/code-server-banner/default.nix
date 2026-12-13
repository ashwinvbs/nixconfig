{
  config,
  lib,
  pkgs,
  ...
}:

let
  # No option of its own: the banner only decorates code-server over the
  # tailnet, so it follows both. Everything it needs is derived from them
  # rather than duplicated here — the password is read out of the config.yaml
  # the unit writes, and the URL depends on whether nginx publishes the service
  # over the tailscale certificate (that vhost lives in
  # components/custompackages/tailscale-cert.nix).
  csUser = config.services.code-server.user;
  csHome = config.users.users.${csUser}.home;

  httpsUrl =
    config.services.tailscale.enable
    && config.services.tailscale.provisionCert.enable
    && config.services.nginx.enable;

  code-server-banner = pkgs.writeShellApplication {
    name = "code-server-banner";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.jq
    ];
    runtimeEnv = {
      CODE_SERVER_CONFIG = "${csHome}/.config/code-server/config.yaml";
      CODE_SERVER_HOSTNAME = config.networking.hostName;
      CODE_SERVER_PORT = toString config.services.code-server.port;
      CODE_SERVER_HTTPS = if httpsUrl then "1" else "0";
    };
    text = builtins.readFile ./code-server-banner.sh;
  };
in
{
  config = lib.mkIf (config.services.code-server.enable && config.services.tailscale.enable) {
    # On PATH so it can be reprinted by hand; the shell init below is the
    # normal caller, and only fires for ssh sessions — a local console or a
    # desktop terminal is already looking at the machine. Printed at shell
    # startup, not when the service starts, so the URL is resolved at runtime
    # and cannot go stale.
    environment.systemPackages = [ code-server-banner ];

    environment.interactiveShellInit = ''
      if [ -n "''${SSH_CONNECTION:-}" ] && [ "$USER" = "${csUser}" ]; then
        ${code-server-banner}/bin/code-server-banner
      fi
    '';
  };
}

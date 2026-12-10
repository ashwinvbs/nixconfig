{
  pkgsUnstable,
  ...
}:

{
  installconfig = {
    hardware = {
      cpu = "intel";
      gpu = [ "intel" ];
      disk.id = "1917298036950001001b448b44ab2d31";
    };
  };

  # goose-cli needs the unstable build (26.11's is older).
  environment.systemPackages = [ pkgsUnstable.goose-cli ];

  services = {
    authproxy = {
      enable = true;

      # Reachable at http://deepinfra.localhost, forwarded to
      # https://api.deepinfra.com with the token injected.
      #
      # The token file is not managed by this repo: create it as
      #   install -m 0640 -o root -g nginx /nix/secrets/deepinfra_api_key
      # so the nginx worker can read it and nobody else can. /nix/secrets is
      # root:root 0711 (traversable, not listable) — see components/users.nix.
      # A missing or unreadable file answers 500 rather than forwarding
      # unauthenticated.
      remotes.deepinfra = {
        remote.hostname = "api.deepinfra.com";
        auth.token = "/nix/secrets/deepinfra_api_key";
      };
    };

    tailscale.provisionCert.enable = true;
    code-server = {
      enable = true;
      user = "ashwin";
      group = "users";
    };
    nginx.enable = true;
  };
}

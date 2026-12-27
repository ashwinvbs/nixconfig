{
  pkgsUnstable,
  vpnwrapPkgs,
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
  environment.systemPackages = [
    pkgsUnstable.goose-cli
    vpnwrapPkgs.vpnwrap
  ];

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

    # One WireGuard identity per provider over a unix socket; vpnwrap runs a
    # command in a namespace that only routes through it. The package ships
    # only pia.
    vpnwrap.provisioner = {
      enable = true;

      # One flat secret per provider, outside the Nix store. Not managed by
      # this repo: create the directory and the credential as root only —
      #   install -d -m 0700 -o root -g root /nix/secrets/vpn-provisioner
      #   install -m 0400 -o root -g root <pia-credential> /nix/secrets/vpn-provisioner/pia
      # systemd copies it into the unit's credential store, so no group reads
      # the file itself.
      secretsDirectory = "/nix/secrets/vpn-provisioner";

      providers.pia.enable = true;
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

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
    tailscale.provisionCert.enable = true;
    code-server = {
      enable = true;
      user = "ashwin";
      group = "users";
    };
    nginx.enable = true;
  };
}

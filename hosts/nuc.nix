{ config, lib, ... }:

{
  config = lib.mkIf (config.networking.hostName == "nuc") {
    installconfig.hardware = {
      cpu = "intel";
      gpu = [ "intel" ];
    };

    # installconfig.hardware.disk.id = "1917298036950001001b448b44ab2d31";

    services = {
      tailscale.provisionCert.enable = true;
      code-server = {
        enable = true;
        user = "ashwin";
        group = "users";
      };
      nginx.enable = true;
    };
  };
}

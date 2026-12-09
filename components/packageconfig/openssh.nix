{
  config,
  lib,
  ...
}:

{
  config = lib.mkMerge [
    ({
      services.openssh.settings = {
        PasswordAuthentication = false;
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
      };
    })

    (lib.mkIf (config.services.openssh.enable && config.installconfig.impermanence.enable) {
      services.openssh.hostKeys = [
        {
          type = "rsa";
          bits = 4096;
          path = "/nix/managed-state/etc/ssh/ssh_host_rsa_key";
        }
        {
          type = "ed25519";
          path = "/nix/managed-state/etc/ssh/ssh_host_ed25519_key";
        }
        {
          type = "mldsa44-ed25519";
          path = "/nix/managed-state/etc/ssh/ssh_host_mldsa44_ed25519_key";
        }
      ];
    })
  ];
}

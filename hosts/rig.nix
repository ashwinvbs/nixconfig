{ config, lib, ... }:

{
  config = lib.mkIf (config.networking.hostName == "rig") {
    installconfig = {
      hardware = {
        cpu = "amd";
        gpu = [ "amd" ];
      };
      workstationComponents = true;
    };

    # TODO: populate with the eui number from `ls /dev/disk/by-id | grep eui`
    # on rig. Until then all partition config is disabled.
    # installconfig.hardware.disk = {
    #   id = null;
    #   systemluks = true;
    # };

    nixpkgs.config.rocmSupport = true;

    services = {
      tailscale.provisionCert.enable = true;
      ollama.enable = true;
      nginx.enable = true;
    };

    # Disable sleep. Seeing some weird issues on this desktop.
    # System automatically wakes up and gets stuck in the sleep wakeup loop
    systemd.targets = {
      sleep.enable = false;
      suspend.enable = false;
      hibernate.enable = false;
      "hybrid-sleep".enable = false;
    };
    services.displayManager.gdm.autoSuspend = false;
  };
}

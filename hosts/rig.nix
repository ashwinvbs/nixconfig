{ ... }:

{
  installconfig = {
    hardware = {
      cpu = "amd";
      gpu = [ "amd" ];
      disk = {
        id = "7cef40813a30008d";
        systemluks = true;
      };
    };
    workstationComponents = true;
  };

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
}

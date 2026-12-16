{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Prioritize nautilus by default when opening directories
  mimeAppsList = pkgs.writeTextFile {
    name = "gnome-mimeapps";
    destination = "/share/applications/mimeapps.list";
    text = ''
      [Default Applications]
      inode/directory=nautilus.desktop;org.gnome.Nautilus.desktop
    '';
  };
in
{
  config = lib.mkIf config.services.desktopManager.gnome.enable {
    # gnome.core-os-services overrides
    services.gnome.gnome-online-accounts.enable = false;
    services.gnome.evolution-data-server.enable = lib.mkForce false;

    # gcr-ssh-agent doesnt seem to work with yubikeys :(
    # and programs.ssh.startAgent conflicts with it.
    services.gnome.gcr-ssh-agent.enable = lib.mkForce false;

    # disable search related packages
    services.gnome.localsearch.enable = lib.mkForce false;
    services.gnome.tinysparql.enable = lib.mkForce false;

    # Unused media discovery/sharing
    services.dleyna.enable = lib.mkForce false;

    # Would like to disable but cannot
    # services.gnome.at-spi2-core.enable = true;

    # gnome.core-shell overrides
    services.gnome.gnome-initial-setup.enable = false;
    services.gnome.gnome-remote-desktop.enable = false;
    services.gnome.gnome-user-share.enable = false;
    services.gnome.rygel.enable = false;
    services.system-config-printer.enable = false;
    services.avahi.enable = false;

    environment.gnome.excludePackages = with pkgs; [
      gnome-tour
      gnome-user-docs
      orca
    ];

    # disable gnome.core-apps and include minimal replacements
    services.gnome.core-apps.enable = false;
    environment.systemPackages = with pkgs; [
      gnome-console
      guake
      nautilus
    ];

    # VTE shell integration for gnome-console
    programs.bash.vteIntegration = true;

    # Guake is a drop-down terminal: it starts hidden and its window is shown on
    # demand, so it belongs to the session rather than to the app list. GNOME
    # reaches graphical-session.target itself (NixOS skips its fake target for
    # systemd-aware sessions), and guake stays in the foreground, so a plain
    # simple service is enough.
    systemd.user.services.guake = {
      description = "Guake drop-down terminal";
      wantedBy = [ "graphical-session.target" ];
      after = [ "graphical-session.target" ];
      partOf = [ "graphical-session.target" ];

      environment.PATH = lib.mkForce "/run/current-system/sw/bin:/run/wrappers/bin";

      serviceConfig = {
        ExecStart = "${pkgs.guake}/bin/guake";
        Restart = "on-failure";
      };
    };

    # Override default mimeapps for nautilus
    environment.sessionVariables.XDG_DATA_DIRS = [ "${mimeAppsList}/share" ];

    services.desktopManager.gnome = {
      extraGSettingsOverrides = ''
        [org.gnome.desktop.interface]
        color-scheme='prefer-dark'

        [org.gnome.mutter]
        dynamic-workspaces=true
        edge-tiling=true
        workspaces-only-on-primary=true

        [org.gnome.shell]
        favorite-apps=[]
        welcome-dialog-last-shown-version='9999999999'
      '';

      extraGSettingsOverridePackages = with pkgs; [
        gsettings-desktop-schemas # for org.gnome.desktop
        mutter # for org.gnome.mutter
        gnome-shell # for org.gnome.shell
      ];
    };
  };
}

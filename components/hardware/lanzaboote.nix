# Secure Boot boot path: lanzaboote replaces the systemd-boot loader with one
# signed Unified Kernel Image (kernel + initrd + cmdline) per generation, and
# installs them through `boot.loader.external` (which disables grub and
# systemd-boot).
#
# Secure Boot itself is a firmware switch: everything here works with it off, in
# which case the UKIs are installed unverified. The signing keys live in
# /var/lib/sbctl: installer/setupnixos.sh creates them before nixos-install
# (lzbt refuses to install unsigned artifacts), and they are persisted because
# every rebuild re-signs with them.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  config = lib.mkIf pkgs.stdenv.hostPlatform.isEfi {
    boot.lanzaboote = {
      enable = true;
      pkiBundle = "/var/lib/sbctl";

      # The boot menu must not be able to append kernel parameters: a UKI's
      # cmdline is otherwise editable before the TPM measures it.
      settings.editor = false;

      # One UKI per generation is ~65 MB (kernel + initrd); an unbounded menu
      # would eventually fill the ESP.
      configurationLimit = 10;
    };

    environment.persistence."/nix/state".directories =
      lib.mkIf config.installconfig.impermanence.enable
        [
          # sbctl signing keys: needed on every rebuild, not just at enrollment.
          {
            directory = "/var/lib/sbctl";
            mode = "0700";
          }
          # TPM SRK and the pcrlock policy. A regenerated SRK makes every sealed
          # LUKS blob permanently unreadable.
          "/var/lib/systemd"
        ];
  };
}

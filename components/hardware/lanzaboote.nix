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

      # One UKI per generation is ~65 MB (kernel + initrd). pcrlock caps this at
      # 4 generations, which is the reason for the small limit.
      configurationLimit = 4;

      # Measured boot: systemd-pcrlock policy over PCR 4 (the lanzaboote stub,
      # which measures kernel, initrd and cmdline) and PCR 7 (the Secure Boot
      # policy). lzbt regenerates the policy at install and
      # systemd-pcrlock-make-policy.service at every boot, so a LUKS token bound
      # to it never has to be re-enrolled when a UKI changes.
      measuredBoot = {
        enable = true;
        pcrs = [
          4
          7
        ];
      };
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

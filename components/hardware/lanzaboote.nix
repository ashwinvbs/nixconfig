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
#
# Measured boot and TPM unsealing are a separate package —
# components/custompackages/tpm_unlock/default.nix. Nothing here needs it.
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
      # cmdline is otherwise editable before the TPM measures it, which would
      # break unsealing (and, with the editor off, cannot be used to smuggle
      # parameters past the signature).
      settings.editor = false;

      # One UKI per generation is ~65 MB (kernel + initrd). Measured boot
      # (components/custompackages/tpm_unlock) caps this at 4 generations —
      # systemd-pcrlock refuses more — and the same limit keeps the ESP
      # comfortable, so it is set unconditionally.
      configurationLimit = 4;
    };

    # State that boot cannot recreate: the sbctl signing keys are used on every
    # rebuild, not just at enrollment, so losing them means re-creating and
    # re-enrolling from UEFI setup mode.
    environment.persistence."/nix/state" = lib.mkIf config.installconfig.impermanence.enable {
      directories = [
        {
          directory = "/var/lib/sbctl";
          mode = "0700";
        }
      ];
    };
  };
}

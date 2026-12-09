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

      # Measured boot: systemd-pcrlock policy over PCR 4 (the boot loader and
      # the lanzaboote stub, which measures kernel, initrd and cmdline) and
      # PCR 7 (the Secure Boot policy). lzbt writes the PCR 4 predictions (one
      # per UKI on the ESP) and systemd-pcrlock-make-policy.service turns them
      # into the policy at every boot. Any change to the prediction rewrites the
      # TPM NV index, and a token sealed against the old contents can never
      # unseal again, so a rebuild that adds a UKI still costs one
      # `setup-autounlock`.
      measuredBoot = {
        enable = true;
        pcrs = [
          4
          7
        ];

        # The policy file is the only record of which NV index and which sealed
        # recovery PIN belong to this machine: without it make-policy picks a
        # fresh random NV index on every boot and the token stops unsealing.
        # It cannot be an impermanence `files` entry — those are file bind
        # mounts, and systemd-pcrlock replaces the policy with an atomic
        # rename(), which fails with EBUSY on a mountpoint. Pointing the tool at
        # the persistent volume directly keeps exactly one file and needs no
        # mount at all. Deliberately outside /nix/state: that tree is
        # impermanence's, and this file is not bind-mounted from it.
        pcrlockPolicy = lib.mkIf config.installconfig.impermanence.enable "/nix/managed-state/var/lib/systemd/pcrlock.json";
      };
    };

    # State that boot cannot recreate. The pcrlock component directory holds the
    # PCR 4 predictions (630-bootloader, 635-lanzaboote) that lzbt writes at
    # install and on every rebuild; those are PE hashes, so nothing else
    # produces them. The PCR 7 components (240-secureboot-policy,
    # 620-secureboot-authority) are rewritten at every boot by the
    # systemd-pcrlock-secureboot-* services, so without this directory PCR 4
    # silently drops out of the policy.
    # The policy file is not persisted here: measuredBoot.pcrlockPolicy points
    # pcrlock at /nix/managed-state instead, because a `files` entry is a bind
    # mount and pcrlock's atomic rename() cannot write through one. Nothing else
    # in /var/lib/systemd needs to survive a reboot — tpm2-srk-public-key.* are
    # the public halves of a key that lives in the TPM.
    environment.persistence."/nix/state" = lib.mkIf config.installconfig.impermanence.enable {
      directories = [
        # sbctl signing keys: needed on every rebuild, not just at enrollment.
        {
          directory = "/var/lib/sbctl";
          mode = "0700";
        }
        "/var/lib/pcrlock.d"
      ];
    };
  };
}

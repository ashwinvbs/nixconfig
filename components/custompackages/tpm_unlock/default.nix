{
  config,
  lib,
  pkgs,
  ...
}:

let
  # Brings a machine from "keys not enrolled" to "volume unsealed by the TPM",
  # doing only what its current state allows. The script body is a separate
  # file because it is long and mostly state machine; its header lists the
  # states and exit codes.
  setup-autounlock = pkgs.writeShellApplication {
    name = "setup-autounlock";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.cryptsetup
      pkgs.jq
      pkgs.openssl
      pkgs.sbctl
      pkgs.systemd
      pkgs.util-linux
    ];
    text = builtins.readFile ./setup_autounlock.sh;
  };
in
{
  # Measured boot: systemd-pcrlock policy over PCR 4 (the boot loader and the
  # lanzaboote stub, which measures kernel, initrd and cmdline) and PCR 7 (the
  # Secure Boot policy). This is what makes TPM unsealing work, and it is
  # deliberately separate from the Secure Boot path in
  # components/hardware/lanzaboote.nix: signing and installing UKIs needs none
  # of it.
  #
  # The dependency runs one way. lzbt — the Secure Boot install hook — writes
  # the PCR 4 predictions (one per UKI on the ESP), so measured boot is only
  # meaningful with lanzaboote enabled. Without those components pcrlock
  # silently drops PCR 4 from the policy, and `setup-autounlock` refuses to seal
  # a policy narrower than PCR 4 + 7.
  config = lib.mkIf (pkgs.stdenv.hostPlatform.isEfi && config.boot.lanzaboote.enable) {
    # The command is only useful where measured boot is: it seals a LUKS
    # keyslot against the pcrlock policy, and refuses to run without one.
    environment.systemPackages = [ setup-autounlock ];

    boot.lanzaboote.measuredBoot = {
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

    # State that boot cannot recreate. The pcrlock component directory holds
    # the PCR 4 predictions (630-bootloader, 635-lanzaboote) that lzbt writes
    # at install and on every rebuild; those are PE hashes, so nothing else
    # produces them. The PCR 7 components (240-secureboot-policy,
    # 620-secureboot-authority) are rewritten at every boot by the
    # systemd-pcrlock-secureboot-* services, so without this directory PCR 4
    # silently drops out of the policy.
    # The policy file is not persisted here: measuredBoot.pcrlockPolicy points
    # pcrlock at /nix/managed-state instead, because a `files` entry is a bind
    # mount and pcrlock's atomic rename() cannot write through one. Nothing
    # else in /var/lib/systemd needs to survive a reboot — tpm2-srk-public-key.*
    # are the public halves of a key that lives in the TPM.
    environment.persistence."/nix/state" = lib.mkIf config.installconfig.impermanence.enable {
      directories = [ "/var/lib/pcrlock.d" ];
    };
  };
}

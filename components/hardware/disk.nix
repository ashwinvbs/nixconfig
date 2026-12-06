# Disk configuration, shared by the physical hosts (nuc, rig, fw).
#
# Partitioning is declarative (disko). `disko.devices` below is the single
# source of truth for the GPT layout, filesystems, swap and LUKS mapping, and
# `disko.nixosModules.disko` (imported by `mkHost`) turns it into
# `fileSystems` / `swapDevices` / `boot.initrd.luks.devices` — the mounts the
# installed system and every rebuild use. The same config drives
# `disko --mode destroy,format,mount` at install time.
#
#   part1 = boot   (EFI system partition, vfat, 2G)
#   part2 = swap   (randomly-encrypted swap, 4G — fixed by design)
#   part3 = /nix   (LUKS container named "nixsystem"; plain ext4 only when
#                   systemluks is set to false)
#
# `installconfig.hardware.disk.id` must be set for a flake-based install: there
# is no generated hardware-configuration.nix, so this is the only source of the
# boot and /nix mounts. With `id` unset nothing is declared and the assertion in
# `hosts/common.nix` fails.
{
  config,
  lib,
  ...
}:

let
  inherit (config.installconfig.hardware.disk) id systemluks;
  hasDisk = id != null && id != "";
  # disko defaults partitions to /dev/disk/by-partlabel/disk-main-<name>. Pin
  # them to the by-id paths instead: that is what the existing partitions use,
  # and it survives a partlabel change.
  diskPart = n: "/dev/disk/by-id/nvme-eui.${id}-part${toString n}";
in
{
  options.installconfig.hardware.disk = {
    id = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Disk identifier under /dev/disk/by-id, without the "nvme-eui." prefix
        and the "-partN" suffix (e.g. "1917298036950001001b448b44ab2d31").
        Partitions are assumed to be numbered: part1 = boot, part2 = swap,
        part3 = /nix. When null or empty, no partition config is emitted.
      '';
    };

    systemluks = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether part3 is a LUKS container (opened at boot as "nixsystem",
        /nix mounted from /dev/mapper/nixsystem). Set to false to format it as
        a plain ext4 filesystem instead.
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf hasDisk {
      assertions = [
        {
          assertion = config.installconfig.impermanence.enable;
          message = ''
            installconfig.hardware.disk.id is set, which configures the
            part1/boot, part2/swap, part3/nix layout for an impermanence root,
            but installconfig.impermanence.enable is false.
          '';
        }
      ];

      # Let systemd-cryptsetup try the TPM token (the pcrlock policy sealed by
      # setup-autounlock) before falling back to the passphrase prompt.
      boot.initrd.luks.devices."nixsystem".crypttabExtraOpts = lib.mkIf systemluks [
        "tpm2-device=auto"
      ];

      disko.devices.disk.main = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-eui.${id}";
        content = {
          type = "gpt";
          partitions = {
            boot = {
              device = diskPart 1;
              size = "2G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [
                  "fmask=0077"
                  "dmask=0077"
                ];
              };
            };
            swap = {
              device = diskPart 2;
              size = "4G";
              type = "8200";
              content = {
                type = "swap";
                randomEncryption = true;
              };
            };
            nix = {
              device = diskPart 3;
              size = "100%";
              type = if systemluks then "8309" else "8300";
              content =
                if systemluks then
                  {
                    type = "luks";
                    name = "nixsystem";
                    content = {
                      type = "filesystem";
                      format = "ext4";
                      mountpoint = "/nix";
                    };
                  }
                else
                  {
                    type = "filesystem";
                    format = "ext4";
                    mountpoint = "/nix";
                  };
            };
          };
        };
      };
    })

    # Root is a tmpfs (impermanence); persistent state lives under /nix. disko
    # does not manage `/`, so it stays here.
    (lib.mkIf config.installconfig.impermanence.enable {
      fileSystems."/" = {
        device = "none";
        fsType = "tmpfs";
        options = [
          "defaults"
          "size=8G"
          "mode=755"
        ];
      };
    })
  ];
}

# Disk/partition configuration, shared by the physical hosts (nuc, rig, fw).
#
# Partition layout convention (enforced by installer/setupfs.ts on new
# installs), referenced through /dev/disk/by-id/nvme-eui.<id>-partN:
#   part1 = boot   (EFI system partition, vfat)
#   part2 = swap   (randomly-encrypted swap, >= 4G)
#   part3 = system (/nix; plain ext4, or LUKS container when systemluks)
#
# Everything here is gated on `installconfig.hardware.disk.id`, which must be
# set for a flake-based install: the flake does not import a generated
# hardware-configuration.nix, so this module is the only source of /boot, /nix
# and swap. With `id` unset the system would come up with no boot or /nix
# mount. Definitions are `mkDefault` so a machine-local module can override.
{
  config,
  lib,
  ...
}:

let
  inherit (config.installconfig.hardware.disk) id systemluks;
  hasDisk = id != null && id != "";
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
        part3 = /nix. When null or empty, all partition config below is
        disabled and hardware-configuration.nix remains authoritative.
      '';
    };

    systemluks = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Whether part3 is a LUKS container (opened at boot as "nixsystem",
        /nix mounted from /dev/mapper/nixsystem) instead of a plain ext4
        filesystem.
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

      fileSystems."/boot" = lib.mkDefault {
        device = diskPart 1;
        fsType = "vfat";
        options = [
          "fmask=0077"
          "dmask=0077"
        ];
      };

      fileSystems."/nix" = lib.mkDefault {
        device = if systemluks then "/dev/mapper/nixsystem" else diskPart 3;
        fsType = "ext4";
      };

      boot.initrd.luks.devices = lib.mkIf systemluks {
        "nixsystem".device = lib.mkDefault (diskPart 3);
      };

      swapDevices = lib.mkDefault [
        {
          device = diskPart 2;
          randomEncryption.enable = true;
        }
      ];
    })

    # Root is a tmpfs (impermanence); persistent state lives under /nix.
    # Lives here (not in hasDisk) because the tmpfs root is an impermanence
    # property, not a disk-layout one; it merges cleanly with a machine's
    # generated hardware-configuration.nix, which defines the same values.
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

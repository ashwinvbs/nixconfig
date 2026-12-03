{
  config,
  lib,
  ...
}:

let
  inherit (config.installconfig.hardware) cpu;
in
{
  options.installconfig.hardware.cpu = lib.mkOption {
    type = lib.types.nullOr (
      lib.types.enum [
        "intel"
        "amd"
      ]
    );
    default = null;
    description = ''
      CPU vendor: "intel" or "amd". Null disables CPU-specific
      configuration. Unlike installconfig.hardware.gpu this is a single
      choice, not a list: a machine can only have one CPU.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf (cpu == "amd") {
      boot.kernelModules = [ "kvm-amd" ];

      hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
    })

    (lib.mkIf (cpu == "intel") {
      boot.initrd.availableKernelModules = [ "thunderbolt" ];
      boot.kernelModules = [ "kvm-intel" ];

      hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
    })
  ];
}

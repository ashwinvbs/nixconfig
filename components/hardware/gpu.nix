{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (config.installconfig.hardware) gpu;
in
{
  options.installconfig.hardware.gpu = lib.mkOption {
    type = lib.types.listOf (
      lib.types.enum [
        "intel"
        "amd"
      ]
    );
    default = [ ];
    description = ''
      GPU driver stacks to enable: "intel" and/or "amd". An empty list
      disables GPU-specific configuration. Multiple values (e.g. a hybrid
      intel iGPU + amd dGPU laptop) enable both stacks.
    '';
  };

  config = lib.mkMerge [
    (lib.mkIf (lib.elem "amd" gpu) {
      environment.systemPackages = with pkgs; [ radeontop ];

      services.xserver.videoDrivers = [ "amdgpu" ];
    })

    (lib.mkIf (lib.elem "intel" gpu) {
      environment.systemPackages = with pkgs; [ intel-gpu-tools ];

      boot.initrd.kernelModules = [ "i915" ];

      environment.variables = {
        VDPAU_DRIVER = "va_gl";
      };

      hardware.graphics.extraPackages = with pkgs; [
        intel-media-driver
        intel-compute-runtime
        vpl-gpu-rt
      ];
    })
  ];
}

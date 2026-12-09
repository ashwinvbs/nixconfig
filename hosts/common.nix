{
  config,
  lib,
  ...
}:
let
  authorizedKeys = [
    "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIO4lFenwqE4JN51v/7H6wB/QUtiSKbC52rMEjT/zWu5+AAAACHNzaDpja2V5"
  ];
in
{
  config = {
    # Only real hosts import this module (mkHost). A runNixOSTest node must not:
    # the harness supplies its own `pkgs`, which makes the nixpkgs.* options
    # read-only there.
    nixpkgs = {
      config = {
        allowUnfree = true;
        android_sdk.accept_license = true;
      };
      hostPlatform = lib.mkDefault "x86_64-linux";
    };

    # The flake does not import a generated hardware-configuration.nix, so a
    # host with no declared disk layout cannot be installed or booted. Assert
    # the property (not the option) so any source of /boot and /nix satisfies it.
    assertions = [
      {
        assertion = config.fileSystems ? "/boot" && config.fileSystems ? "/nix";
        message = ''
          Host '${config.networking.hostName}' declares no /boot and /nix filesystem.
          Set installconfig.hardware.disk.id in hosts/${config.networking.hostName}.nix
          (see components/hardware/disk.nix); without it the system cannot be
          installed or booted.
        '';
      }
    ];

    installconfig.users.ashwin = {
      fullname = "Ashwin Balasubramaniyan";
      isAdmin = true;
    };

    installconfig.users.scratch = {
      persist = {
        directories = [ ];
        files = [ ];
      };
    };

    users.users.ashwin.openssh.authorizedKeys.keys = authorizedKeys;
    boot.initrd.network.ssh.authorizedKeys = authorizedKeys;
  };
}

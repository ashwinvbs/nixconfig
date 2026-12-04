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
    # TODO: Figure our how to move this to components.
    # For now keep here as this conflicts with test framework.
    # (Same for nixpkgs.hostPlatform: the test harness supplies pkgs to
    # nodes, making these read-only there.)
    nixpkgs = {
      config = {
        allowUnfree = true;
        android_sdk.accept_license = true;
      };
      hostPlatform = lib.mkDefault "x86_64-linux";
    };

    installconfig.users.ashwin = {
      fullname = "Ashwin Balasubramaniyan";
      isAdmin = true;
    };

    users.users.ashwin.openssh.authorizedKeys.keys = authorizedKeys;
    boot.initrd.network.ssh.authorizedKeys = authorizedKeys;
  };
}

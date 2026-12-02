{
  config,
  lib,
  ...
}:

let
  inherit (lib) mkIf mkOption types;

  defaultPersist = {
    directories = [
      ".local"
      ".rustup"
      ".var/app"
      ".vscode-oss"
      "Documents"
      "Downloads"
      "Music"
      "Projects"
      {
        directory = ".android";
        mode = "0750";
      }
      {
        directory = ".config";
        mode = "0700";
      }
      {
        directory = ".ssh";
        mode = "0700";
      }
    ];
    files = [
      ".bash_history"
      ".gitconfig"
    ];
  };

  userType = types.submodule (
    { name, ... }:
    {
      options = {
        fullname = mkOption {
          type = types.str;
          default = name;
          description = "Full name of the user (users.users.<name>.description).";
        };

        passprefix = mkOption {
          type = types.str;
          default = name;
          description = "Password file prefix; reads /etc/nixos/secrets/<passprefix>_pass.txt.";
        };

        isAdmin = mkOption {
          type = types.bool;
          default = false;
          description = "Add admin groups (wheel, dialout, plus scanner/lp/libvirtd when enabled).";
        };

        persist = mkOption {
          type = types.attrs;
          default = defaultPersist;
          description = "Impermanence persistence for the user, assigned to environment.persistence.\"/nix/state\".users.<name>.";
        };
      };
    }
  );
in
{
  options.installconfig.users = mkOption {
    type = types.attrsOf userType;
    default = { };
    description = "Declarative user accounts, keyed by user name.";
  };

  config = {
    users.users = lib.mapAttrs (shortname: user: {
      isNormalUser = true;
      description = user.fullname;
      hashedPassword =
        if builtins.pathExists "/etc/nixos/secrets/${user.passprefix}_pass.txt" then
          lib.strings.fileContents "/etc/nixos/secrets/${user.passprefix}_pass.txt"
        else
          null;
      extraGroups = lib.optionals user.isAdmin (
        [
          "dialout"
          "wheel"
        ]
        ++ lib.optional config.hardware.sane.enable "scanner"
        ++ lib.optional config.services.printing.enable "lp"
        ++ lib.optional config.virtualisation.libvirtd.enable "libvirtd"
      );
    }) config.installconfig.users;

    environment.persistence."/nix/state" = mkIf config.installconfig.impermanence.enable {
      users = lib.mapAttrs (_: user: user.persist) config.installconfig.users;
    };
  };
}

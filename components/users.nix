{
  config,
  lib,
  pkgs,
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
      # .bash_history only. Not .gitconfig: impermanence's `auto` method links it
      # with a symlink when the target does not exist yet, and `git config
      # --global` replaces that symlink with a regular file (it writes a lockfile
      # and renames it into place), so writes silently stopped surviving a
      # reboot. Git reads ~/.config/git/config by default, which lives inside the
      # persisted .config directory above.
      ".bash_history"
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
          description = "Password file prefix; reads /nix/secrets/<passprefix>_pass.txt.";
        };

        isAdmin = mkOption {
          type = types.bool;
          default = false;
          description = "Add admin groups (wheel, dialout, plus scanner/lp/libvirtd/vpnwrap when enabled).";
        };

        persist = mkOption {
          type = types.attrs;
          default = defaultPersist;
          description = "Impermanence persistence for the user, assigned to environment.persistence.\"/nix/state\".users.<name>.";
        };
      };
    }
  );

  # Prompts for each user's password file, driven by installconfig.users.
  # installer/setupnixos.sh builds and runs this after nixos-install; it also
  # works on a running system (`setup-passwords /`).
  setupPasswords = pkgs.writeShellApplication {
    name = "setup-passwords";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.mkpasswd
    ];
    text = ''
      root="''${1:-/mnt}"
      secrets="$root/nix/secrets"
      # 0711: every account may traverse (open by name) but not list. The
      # directory stays root:root and is shared by every secret; what protects
      # an individual secret is its own mode, e.g. 0600 root:root for something
      # only root needs, 0640 root:<service group> for a service token.
      install -d -m 0711 "$secrets"
    ''
    + lib.concatStringsSep "\n" (
      lib.mapAttrsToList (name: user: ''
        file="$secrets/${user.passprefix}_pass.txt"
        if [ ! -e "$file" ]; then
          while true; do
            read -r -s -p "Password for ${name} (empty to skip): " pass || {
              echo
              echo "aborted" >&2
              exit 1
            }
            echo
            if [ -z "$pass" ]; then
              break
            fi
            if [ "''${#pass}" -ge 5 ]; then
              printf '%s' "$pass" | mkpasswd -s -m sha-512 > "$file"
              chmod 0600 "$file"
              break
            fi
            echo "Password must be at least 5 characters." >&2
          done
        fi
      '') config.installconfig.users
    );
  };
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
      hashedPasswordFile = "/nix/secrets/${user.passprefix}_pass.txt";
      extraGroups = lib.optionals user.isAdmin (
        [
          "dialout"
          "wheel"
        ]
        ++ lib.optional config.hardware.sane.enable "scanner"
        ++ lib.optional config.services.printing.enable "lp"
        ++ lib.optional config.virtualisation.libvirtd.enable "libvirtd"
        # `or false`: the test VM imports components/ without the vpnwrap
        # module, which is what declares the option.
        ++ lib.optional (config.services.vpnwrap.provisioner.enable or false) "vpnwrap"
      );
    }) config.installconfig.users;

    # The directory is shared and service-agnostic: root:root, traversable but
    # not listable. Individual secrets gate access through their own mode, so
    # no service owns the directory. Re-applied every boot because
    # setupPasswords' `install -d` resets the mode whenever it is re-run.
    systemd.tmpfiles.rules = [ "d /nix/secrets 0711 root root" ];

    environment.persistence."/nix/state" = mkIf config.installconfig.impermanence.enable {
      users = lib.mapAttrs (_: user: user.persist) config.installconfig.users;
    };

    system.build.setupPasswords = setupPasswords;
  };
}

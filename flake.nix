{
  description = "Ashwin's NixOS configuration";

  inputs = {
    # Single nixpkgs pin for hosts and tests, on the release branch the
    # machines run.
    nixpkgs.url = "github:nixos/nixpkgs/nixos-26.11";

    # programs.sqlite (the command-not-found database) is produced by Hydra and
    # ships only in the channel tarball, never in the nixpkgs git tree. Pinned
    # to the same release as nixpkgs.
    nixpkgs-channel = {
      url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
      flake = false;
    };

    # Persistence module, imported by mkHost. The test harness has no flake in
    # scope and derives the same pin from flake.lock in
    # components/test/testvm.nix.
    impermanence = {
      url = "github:nix-community/impermanence";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Packages that are too old in the release branch (currently only goose-cli
    # on nuc). Exposed to host modules as `pkgsUnstable`.
    nixpkgs-unstable.url = "github:nixos/nixpkgs/nixos-unstable";

    # Declarative partitioning; also the installer's partitioning tool.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secure Boot: signs the boot chain and installs a UKI per generation.
    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # vpnwrap: the WireGuard-namespace command and the identity provisioner
    # that mints the configs it uses. Module in mkHost, packages as
    # `vpnwrapPkgs`.
    vpnwrap = {
      url = "github:ashwinvbs/vpnwrap";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      nixpkgs,
      nixpkgs-channel,
      impermanence,
      nixpkgs-unstable,
      disko,
      lanzaboote,
      vpnwrap,
      ...
    }:
    let
      inherit (nixpkgs) lib;

      # This repository, as a flake reference. Used by autoUpgrade and the
      # nixos-update command; handed to modules via specialArgs.
      flakeRef = "github:ashwinvbs/nixconfig";

      # One module per host in hosts/; mkHost imports only the matching one.
      hostnames = [
        "nuc"
        "rig"
        "fw"
      ];

      # A host is the shared module tree plus common.nix plus its own host
      # module. The inline module pins the host name and the command-not-found
      # database (which comes from the nixpkgs-channel input).
      mkHost =
        hostname:
        lib.nixosSystem {
          specialArgs = {
            inherit flakeRef;
            pkgsUnstable = nixpkgs-unstable.legacyPackages.x86_64-linux;
            # The vpnwrap flake's packages (command, sandbox, service).
            vpnwrapPkgs = vpnwrap.packages.x86_64-linux;
          };
          modules = [
            ./components
            ./hosts/common.nix
            ./hosts/${hostname}.nix
            disko.nixosModules.disko
            impermanence.nixosModules.impermanence
            lanzaboote.nixosModules.lanzaboote
            vpnwrap.nixosModules.vpn-provisioner
            {
              networking.hostName = hostname;
              programs.command-not-found.dbPath = nixpkgs-channel + "/nixos/programs.sqlite";
            }
          ];
        };
    in
    {
      # One formatter for the whole tree: Nix, shell and Markdown.
      formatter.x86_64-linux =
        let
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
        in
        pkgs.treefmt.withConfig {
          settings.formatter = {
            nixfmt = {
              command = "${pkgs.nixfmt}/bin/nixfmt";
              includes = [ "*.nix" ];
            };
            shfmt = {
              command = "${pkgs.shfmt}/bin/shfmt";
              options = [
                "-i"
                "2"
                "-ci"
              ];
              includes = [ "*.sh" ];
            };
            mdformat = {
              command = "${pkgs.mdformat}/bin/mdformat";
              includes = [ "*.md" ];
            };
          };
        };

      nixosConfigurations = lib.genAttrs hostnames mkHost;
    };
}

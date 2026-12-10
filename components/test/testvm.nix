# If building in isolation, build with the following command
# NIXPKGS_ALLOW_UNFREE=1 nix-build '<nixpkgs/nixos>' -A vm -I nixpkgs=channel:nixos-26.11 -I nixos-config=./testvm.nix
# Ref: https://nix.dev/tutorials/nixos/nixos-configuration-on-vm

{ lib, pkgs, ... }:

let
  # Hosts get the impermanence module from flake.nix's mkHost. The test harness
  # is a plain `nix-build` with no flake in scope, so derive the *same* pin from
  # flake.lock: the locked `github` rev is archive-fetchable, and the narHash is
  # exactly the unpacked-tree hash `fetchTarball` wants. Single source of truth —
  # `nix flake update impermanence` moves both hosts and tests.
  impermanence = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes.impermanence.locked;
  impermanenceModule =
    builtins.fetchTarball {
      url = "https://github.com/${impermanence.owner}/${impermanence.repo}/archive/${impermanence.rev}.tar.gz";
      sha256 = impermanence.narHash;
    }
    + "/nixos.nix";
  # components/hardware/disk.nix defines `disko.devices`; the module has to be
  # in the evaluation even when no disk is configured (as in this VM).
  disko = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes.disko.locked;
  diskoModule =
    builtins.fetchTarball {
      url = "https://github.com/${disko.owner}/${disko.repo}/archive/${disko.rev}.tar.gz";
      sha256 = disko.narHash;
    }
    + "/module.nix";

  # components/hardware/hostplatform.nix configures lanzaboote, so its options
  # must exist here too. It is a single module file with no imports, so the
  # tarball can be imported directly.
  lanzaboote = (builtins.fromJSON (builtins.readFile ../../flake.lock)).nodes.lanzaboote.locked;
  lanzabooteModule =
    builtins.fetchTarball {
      url = "https://github.com/${lanzaboote.owner}/${lanzaboote.repo}/archive/${lanzaboote.rev}.tar.gz";
      sha256 = lanzaboote.narHash;
    }
    + "/nix/modules/lanzaboote.nix";
in
{
  # Test-side copy of flake.nix's `flakeRef` (the harness has no flake in scope;
  # components/packageconfig/autoupgrade.nix and custompackages/cli/ take it as a
  # module argument).
  _module.args.flakeRef = "github:ashwinvbs/nixconfig";

  # A synthetic "testing" host: components/ plus the external modules it relies
  # on. Importing ../../hosts would add hosts/common.nix (the ashwin user, and
  # nixpkgs.* settings that are read-only under runNixOSTest) and shift testuser
  # off uid 1000.
  imports = [
    ../../components
    impermanenceModule
    diskoModule
    lanzabooteModule
  ];

  # The install hook never runs in a VM test (qemu boots with -kernel) and lzbt
  # is not in nixpkgs, so this stub exists only to satisfy the option type.
  boot.lanzaboote.package = pkgs.runCommand "lzbt-stub" { meta.mainProgram = "lzbt"; } ''
    mkdir -p $out/bin
    printf '#!/bin/sh\nexit 1\n' > $out/bin/lzbt
    chmod +x $out/bin/lzbt
  '';

  services.displayManager.autoLogin = {
    enable = true;
    user = "testuser";
  };

  networking.hostName = "testing";

  installconfig = {
    users.testuser = {
      fullname = "Test User";
      isAdmin = true;
      passprefix = "../../blarg";
    };
    impermanence = {
      retainLogs = true;
    };
    devtools = true;
    godotdev = true;
    hardware.gpu = [
      "intel"
      "amd"
    ];
    workstationComponents = true;
    enableVirtualCamera = true;
  };

  programs.firefox.enable = true;

  hardware = {
    sane.enable = true;
  };

  services = {
    audiosink.enable = true;

    # Coverage for components/custompackages/authproxy. The token is never
    # read at evaluation time, so the path need not exist here.
    authproxy = {
      enable = true;
      remotes.example = {
        remote.hostname = "example.com";
        auth.token = "/nix/secrets/example-token";
      };
    };

    code-server = {
      enable = true;
      user = "testuser";
      group = "users";
    };
    fprintd.enable = true;
    ollama.enable = true;
    postgresql.enable = true;
    printing.enable = true;
    tailscale.enable = true;
    tailscale.provisionCert.enable = true;
    nginx.enable = true;
  };

  virtualisation = {
    # Required to test impermanence
    # Yes, persistent storage is also on tmpfs,
    # but this config does exercise all paths of impermanence
    # - persistent path creation and mounting onto tmpfs root.
    diskImage = null;

    docker.enable = true;
    libvirtd.enable = true;
    waydroid.enable = true;
  };
}

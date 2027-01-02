#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: buildvm [--run] [path]

Build a throwaway VM from a config file, or from a directory containing
default.nix (default: .). The build runs in the config's directory, so its
`result` link lands there and is kept after the script exits.

  --run    start the VM once it is built
  -h       show this help
EOF
}

run_vm=false
arg_path=""

while [ "$#" -gt 0 ]; do
  case "$1" in
  --run)
    run_vm=true
    shift
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  --)
    shift
    break
    ;;
  -*)
    echo "Error: unknown option: $1" >&2
    usage >&2
    exit 1
    ;;
  *)
    if [ -n "$arg_path" ]; then
      echo "Error: only one path may be given" >&2
      exit 1
    fi
    arg_path=$1
    shift
    ;;
  esac
done
[ "$#" -eq 0 ] || {
  echo "Error: unexpected argument: $1" >&2
  exit 1
}
arg_path=${arg_path:-.}

# Validate: must be a file OR a directory containing default.nix
if [ -f "$arg_path" ]; then
  :
elif [ -d "$arg_path" ] && [ -f "$arg_path/default.nix" ]; then
  :
else
  echo "Error: '$arg_path' must be a file or a directory containing default.nix" >&2
  exit 1
fi

config_path=$(readlink -f "$arg_path")

# Build from here, not from the temp dir, so `result` is created next to the
# config and survives the script: the config directory for a directory input,
# the directory holding the file for a file input.
if [ -d "$config_path" ]; then
  config_dir=$config_path
else
  config_dir=$(dirname "$config_path")
fi

echo "Building a vm to test $config_path"

machine_name=test_machine

tempdir=$(mktemp -d)
trap 'rm -rf "$tempdir"' EXIT

cat >"$tempdir/$machine_name.nix" <<EOF
{ config, lib, pkgs, ... }:
{
  imports = [ $config_path ];

  security.sudo.extraConfig = "user  ALL=NOPASSWD:/run/current-system/sw/bin/poweroff";

  networking.hostName = "$machine_name";
  users.users.user = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    password = "password";
  };

  # The same size reductions components/base.nix and
  # components/packageconfig/workstation.nix apply: the imported config may be a
  # single module rather than the repo's tree, so carry them here.
  documentation.enable = false;
  services.speechd.enable = false;

  # Disable background indexing to prevent boot lockups
  services.gnome.localsearch.enable = lib.mkForce false;
  services.gnome.tinysparql.enable = lib.mkForce false;

  services = {
    displayManager.gdm.enable = true;
    desktopManager.gnome.enable = true;
  };

  # gnome.core-os-services overrides, carried over from
  # components/packageconfig/gnome.nix: the test image should not carry
  # packages the real system does not have.
  services.gnome.gnome-online-accounts.enable = false;
  services.gnome.evolution-data-server.enable = lib.mkForce false;

  # gcr-ssh-agent doesnt seem to work with yubikeys :(
  # and programs.ssh.startAgent conflicts with it.
  services.gnome.gcr-ssh-agent.enable = lib.mkForce false;

  # Unused media discovery/sharing
  services.dleyna.enable = lib.mkForce false;

  # Would like to disable but cannot
  # services.gnome.at-spi2-core.enable = true;

  # gnome.core-shell overrides
  services.gnome.gnome-initial-setup.enable = false;
  services.gnome.gnome-remote-desktop.enable = false;
  services.gnome.gnome-user-share.enable = false;
  services.gnome.rygel.enable = false;
  services.system-config-printer.enable = false;
  services.avahi.enable = false;

  environment.gnome.excludePackages = with pkgs; [
    gnome-tour
    gnome-user-docs
    orca
  ];

  # disable gnome.core-apps and include minimal replacements
  services.gnome.core-apps.enable = false;
  environment.systemPackages = with pkgs; [
    epiphany
    gnome-console
    nautilus
  ];

  # VTE shell integration for gnome-console
  programs.bash.vteIntegration = true;

  services.displayManager = {
    autoLogin.enable = true;
    autoLogin.user = "user";
  };

  # All overrides MUST go inside vmVariant to be picked up by system.build.vm
  virtualisation.vmVariant.virtualisation = {

    # Root is a tmpfs and /nix comes from a store image built just before the
    # VM starts, so no qcow2 is written and nothing of the host's store is
    # mounted in the guest: the VM is fully ephemeral. There is no bootloader
    # either — no disk to carry it — so the kernel and initrd are passed to
    # qemu directly (directBoot).
    diskImage = null;
    useBootLoader = false;
    useNixStoreImage = true;

    memorySize = 6144; # 6 GB RAM
    cores = 8;         # 8 CPU Cores

    qemu.options = [
        # Generic AMD server processor profile. Hides the exact CPU model
        # but retains modern instruction sets (AVX2) for acceptable performance.
        "-cpu host,model-id=Common-KVM-Processor,family=15,model=6,stepping=1"

        # Standard virtual GPU. Forces the guest to use software rendering (llvmpipe).
        "-vga virtio"

        # Basic GTK window without host OpenGL hooks.
        "-display gtk"

        # The xchg share over 9p instead of virtiofs: nixpkgs uses virtiofs on
        # Linux hosts unconditionally, so the share is passed to qemu by hand
        # and mounted in the guest below.
        "-virtfs local,path=\$TMPDIR/xchg,security_model=none,mount_tag=xchg"
    ];

    # No virtiofs shares at all; the xchg directory is the 9p mount below.
    sharedDirectories = lib.mkForce { };

    # Guest side of the 9p share, with the options nixpkgs generates for a
    # writable 9p shared directory.
    fileSystems."/tmp/xchg" = {
      device = "xchg";
      fsType = "9p";
      neededForBoot = true;
      options = [
        "trans=virtio"
        "version=9p2000.L"
        "msize=16384"
        "x-systemd.requires=modprobe@9pnet_virtio.service"
      ];
    };
  };
}
EOF

echo "Building $tempdir/$machine_name.nix"

cd "$config_dir"

# CRITICAL: Build config.system.build.vm
# Do NOT build vmWithBootLoader, as that ignores vmVariant.
nix-build '<nixpkgs/nixos>' \
  -A config.system.build.vm \
  -I "nixpkgs=channel:nixos-$(nixos-version | cut -d. -f1,2)" \
  -I "nixos-config=$tempdir/$machine_name.nix"

if [ "$run_vm" = true ]; then
  "./result/bin/run-$machine_name-vm"
else
  echo "Built $(readlink -f result)"
  echo "Run it with: $config_dir/result/bin/run-$machine_name-vm"
fi

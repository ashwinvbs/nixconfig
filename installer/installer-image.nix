# Build with following command
# nix-build '<nixpkgs/nixos>' -A config.system.build.isoImage -I nixos-config=installer-image.nix
{
  lib,
  pkgs,
  ...
}:
let
  # setupfs.ts (Deno) is the single filesystem setup script. Its jsr deps are
  # pinned by deno.json/deno.lock, bundled here so the lock is enforced at run
  # time. First invocation fetches the pinned jsr deps (the ISO's install flow
  # needs network anyway) into DENO_DIR.
  setupfs-src = pkgs.runCommand "setupfs-src" { } ''
    mkdir -p $out
    cp ${./setupfs.ts} $out/setupfs.ts
    cp ${../deno.json} $out/deno.json
    cp ${../deno.lock} $out/deno.lock
  '';
  setupfs-script = pkgs.writeShellScriptBin "setupfs" ''
    export DENO_DIR=''${DENO_DIR:-/tmp/deno-cache}
    # Copy out of the read-only store: deno may refresh the lock on resolve.
    workdir="''${DENO_DIR}/setupfs"
    mkdir -p "$workdir"
    cp -f ${setupfs-src}/* "$workdir"/
    cd "$workdir"
    exec ${pkgs.deno}/bin/deno run --allow-all setupfs.ts "$@"
  '';
  setupnixos-script = pkgs.writeShellScriptBin "setupnixos" ''
    set -euo pipefail

    host="''${1:-}"
    if [ -z "$host" ]; then
      echo "Usage: setupnixos <host>    # e.g. setupnixos nuc" >&2
      echo "The flake must be reachable from the installer." >&2
      exit 1
    fi

    exec nixos-install --no-root-passwd --option tarball-ttl 0 \
      --flake "github:ashwinvbs/nixconfig#$host"
  '';
in
{
  imports = [
    <nixpkgs/nixos/modules/installer/cd-dvd/installation-cd-graphical-gnome.nix>

    # Provide an initial copy of the NixOS channel so that the user
    # doesn't need to run "nix-channel --update" first.
    <nixpkgs/nixos/modules/installer/cd-dvd/channel.nix>
  ];

  # Enable the OpenSSH daemon.
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = lib.mkForce "no";
    };
  };

  # Allow ssh login for user nixos
  users.users.nixos.openssh.authorizedKeys.keys = [
    "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDBovRDhgavqQPYZYMg70tBP3Ibs1o2qSHSAgz4nW89BQwaosDYvmSK0QvT+J8hDVyvIXyaaHMzHONGavMDLVPhUwe1xt6XzrrFNfpZmquLyP9xMRZkxca/c1ZQpD3pL+n7yvY8DMn+6o6B3LPkwYZqbxPlernS1BYQjQbVBMFrkbMzFtacc+GM+fwku2BueOQuNMlrAKdQBTuDLaMlUQyws0CI9PgbB2NSzsmWWohz/r2nWYZmtVAYAjjdRDuoWgL+sUrCQiiDawctHVNHFfkHK1stY3ywD6FOxnm0tvdX8J0ojdCGZdC/LxdxAfdpbN7VmBM9Gw+uyg/ha6LAXaMFEENTYE6JgaWROJNIULHFq2184lSH0P5MVltcywRSvblZZ1vzVwMFrt5HCrJpRa+ROP/HnSUjzN1BmfJMepEAPQTiXSzRQgo0ymX14Oft95w5m+Q5dV0uhuXtSO6ao66EAXcqgSMChUuqqX7MBIu9xxErezfRgesTJOgvRJrtvUk="
  ];

  environment.systemPackages = [
    setupfs-script
    setupnixos-script
  ];
}

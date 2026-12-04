# Ashwin's NixOS configuration

My personal, modular NixOS system configuration, plus an installer image and
standalone embedded/SBC (Raspberry Pi, PinePhone) images.

The system is defined by [`flake.nix`](./flake.nix): one
`nixosConfigurations.<host>` per machine (`nuc`, `rig`, `fw`), all built from the
same module tree in `components/` + `hosts/`. See [`AGENTS.md`](./AGENTS.md) for
the repository map, the module conventions, and all build/test harnesses — this
file only covers user-facing install and maintenance.

## Requirements

- A NixOS installer environment (for installs) — see `installer/`.
- Network access during install and update: the flake is fetched from GitHub and
  its inputs (`flake.lock`) from their pinned URLs.
- Deno, for `installer/setupfs.ts` (pinned via `deno.json` / `deno.lock`; the
  installer image bundles it).

## Installation

1. Boot the installer image and prepare the filesystem:

   ```sh
   setupfs --disk /dev/<disk> --machine <hostname> [--swapsize <GiB>=4] [--encrypt|--no-encrypt]
   ```

   `setupfs` (the Deno script `installer/setupfs.ts`) partitions the disk in a
   fixed, load-bearing order (part1 = boot, part2 = swap ≥ 4 GiB, part3 =
   /nix — referenced by `components/hardware/disk.nix`) and seeds
   `/nix/secrets/ashwin_pass.txt`. It does not write a configuration: boot and
   disk layout come from `components/hardware/` (see `installconfig.hardware.disk.id`
   in the host module).

2. Install the system from the flake:

   ```sh
   setupnixos <hostname>
   ```

   This runs `nixos-install --no-root-passwd --flake
   github:ashwinvbs/nixconfig#<hostname>`. The host must declare its disk layout
   (`installconfig.hardware.disk.id`); the flake does not import a generated
   `hardware-configuration.nix`; `hosts/common.nix` asserts `/boot` and `/nix`
   are present, so evaluation fails loudly instead of installing an unbootable
   system.

3. Add additional user passwords with
   `mkpasswd -m sha-512 > /nix/secrets/<passprefix>_pass.txt` (see
   `components/users.nix`; `ashwin` is seeded by `setupfs`).

`/etc/nixos` is not used and not persisted: the configuration lives entirely in
this repo. NixOS recreates `/etc/nixos` as an empty directory on every boot
(`stage-2-init.sh`), so there is nothing to preserve there. If you need a
machine's hardware details, generate them on demand on the running system:
`nixos-generate-config --show-hardware-config`. `flake.lock` pins
nixpkgs (and the channel tarball that supplies `programs.sqlite`).

## System maintenance

Machines follow this repo's default branch (the reference is the `flakeRef`
constant in `flake.nix`, passed to modules via `specialArgs`).
`system.autoUpgrade` (`components/packageconfig/autoupgrade.nix`) runs daily with
`nixos-rebuild <operation> --refresh --flake github:ashwinvbs/nixconfig#<host>`;
`--refresh` re-resolves the flake inputs, so it picks up new commits and a new
`nixos-26.11` snapshot.

Commands available on configured hosts (defined in `components/customcommands/`):

- `nixos-update` — `nixos-rebuild boot --refresh --flake
  github:ashwinvbs/nixconfig#$(hostname)`.
- `reboot-to-firmware` — reboot straight into firmware setup.
- `ssh-forward <host> <port>`, `ssh-keepalive <host>`, `debug-kernel-interrupts`.
- `test-nixconfig [path]` — build and run a throwaway VM from a module file or
  from a checkout (a directory containing `components/` + `hosts/`).

Bumping nixpkgs is a repo change: edit `inputs.nixpkgs.url` (or run
`nix flake update`) and push. `nixpkgs` and `nixpkgs-channel` must stay on the
same rev; `nix flake update` bumps both.

`reboot-to-firmware` and `nixos-update` affect the running system — double-check
before using them.

## Migrating a machine from the old channel-based path

The root `default.nix` is gone, so `/etc/nixos/configuration.nix` no longer
builds. On a machine that still uses it, `system.autoUpgrade` will fail (a hard
eval error — it stays on its current generation) until the machine is switched
over once:

```sh
sudo nixos-rebuild switch --flake github:ashwinvbs/nixconfig#$(hostname)
```

After that, `autoUpgrade` and `nixos-update` maintain it from the flake, and
`/etc/nixos` can be left empty.

## License

Personal configuration; no license file is currently provided.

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
- `disko` for partitioning — the installer image ships it.

## Installation

1. Boot the installer image and run:

   ```sh
   setupnixos <hostname>
   ```

   (The same flow is `installer/setupnixos.sh`, runnable on any machine with Nix
   — its `nix-shell` shebang pulls `disko`, `nixos-install-tools`, `mkpasswd` and
   `sbctl` from a pinned nixpkgs, so nothing needs to be installed first:
   `chmod +x setupnixos.sh && sudo ./setupnixos.sh <hostname>`.)

   One shot:

   - `disko --mode destroy,format,mount --flake github:ashwinvbs/nixconfig#<hostname>` partitions and mounts. The layout is
     declarative (`components/hardware/disk.nix`), keyed by
     `installconfig.hardware.disk.{id,systemluks}` in the host module:
     part1 = boot (EFI, 2 GiB), part2 = swap (4 GiB, randomly encrypted),
     part3 = /nix (LUKS by default; `systemluks = false` gives a plain ext4
     filesystem instead). disko prompts for the LUKS passphrase when formatting.
   - `sbctl create-keys` generates the Secure Boot signing keys inside the
     target. They are needed before `nixos-install`, which runs the bootloader
     installer chrooted and `lzbt` refuses to install unsigned artifacts. They
     are written to `/var/lib/sbctl` for that step and copied to
     `/nix/state/var/lib/sbctl`, which impermanence binds over it at boot.
   - `nixos-install --no-root-passwd --no-channel-copy --flake …#<hostname>`
     installs the system. The host must declare its disk layout
     (`installconfig.hardware.disk.id`); the flake does not import a generated
     `hardware-configuration.nix`, and `hosts/common.nix` asserts `/boot` and
     `/nix`, so evaluation fails loudly instead of installing an unbootable
     system.
   - The bootloader hook inside that install writes the pcrlock components for
     the first generation (`/var/lib/pcrlock.d/630-bootloader.pcrlock.d` and
     `635-lanzaboote.pcrlock.d`). Only `lzbt` ever writes them and it does not
     run again until the first rebuild, so they are copied to
     `/nix/state/var/lib/pcrlock.d` — without them the first boot's policy has
     no PCR 4 prediction and pcrlock silently drops PCR 4 from the mask.
   - It then runs the generated `system.build.setupPasswords`, which prompts
     once per `installconfig.users` entry and writes
     `/nix/secrets/<passprefix>_pass.txt` (empty input skips that user). This is
     safe after the install because `nixos-install` does not run the target's
     activation; the files only have to exist before the first boot.

1. After the first boot, check that the random-encrypted swap came up:

   ```sh
   swapon --show
   ```

   The swap partition is formatted during install but not activated there.

1. Add additional user passwords with
   `mkpasswd -m sha-512 > /nix/secrets/<passprefix>_pass.txt` (see
   `components/users.nix`; `ashwin` is seeded by `setupnixos`).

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
`nixos-rebuild <operation> --refresh --flake github:ashwinvbs/nixconfig#<host>`.
`--refresh` only zeroes Nix's download caches: it re-fetches the repo, so new
commits land, but it does not touch `flake.lock`, so the package versions stay
exactly what the lock pins.

Commands available on configured hosts (defined in `components/custompackages/cli/`):

- `nixos-update` — `nixos-rebuild boot --refresh --flake github:ashwinvbs/nixconfig#$(hostname)`.
- `prune-generations [n]` — prune the profile to `n` generations (default 3)
  while keeping the booted and current ones, so the next generation still fits
  lanzaboote's four ESP slots; `nixos-update` and the daily upgrade run it
  first.
- `reboot-to-firmware` — reboot straight into firmware setup.
- `setup-autounlock` — enroll the Secure Boot keys and/or seal the LUKS volume to
  the TPM, depending on the machine's state (see below).
- `ssh-forward <host> <port>`, `ssh-keepalive <host>`, `debug-kernel-interrupts`.
- `buildvm [--run] [path]` — build a throwaway VM from a module file or
  from a checkout (a directory containing `components/` + `hosts/`). The build
  runs in the config's directory and leaves `result` there; the VM starts only
  with `--run`.

Package versions therefore move only when the lock moves. Bumping it is a repo
change: run `nix flake update` (or edit `inputs.nixpkgs.url` for a release bump),
commit and push; each host picks the new snapshot up on its next upgrade run. The
`flake-lock` workflow does this daily: it updates the lock, checks that every host
still evaluates (no derivation is built), and pushes the commit only if that
passes.
`nixpkgs` and `nixpkgs-channel` must stay on the same rev — `nix flake update`
bumps both.

`reboot-to-firmware` and `nixos-update` affect the running system — double-check
before using them.

### TPM auto-unlock

The LUKS volume on `/nix` has a second keyslot sealed to a TPM policy
(`systemd-pcrlock`) over PCR 4 (the boot loader and the signed UKI, i.e. kernel +
initrd + cmdline) and PCR 7 (the Secure Boot policy). The policy file lives at
`/nix/managed-state/var/lib/systemd/pcrlock.json`: it is the only record of which
TPM NV index and sealed recovery PIN belong to this machine, so it has to survive
reboots, and it is deliberately not an impermanence bind mount (pcrlock rewrites
it with an atomic `rename()`, which cannot write through one).

The profile is kept at three generations at most, so the upgrade's own
generation still fits lanzaboote's four ESP slots: `prune-generations` (run by
`nixos-update` and before every automatic upgrade) prunes the profile to three
generations, always keeping the booted and the current one, and the daily GC
never prunes generations — an age-based prune deleted the *booted* one, whose UKI
the policy is built from.

Any change to the prediction — a rebuild that adds a UKI changes the set of
bootable images, a firmware or `dbx` update moves PCR 7 — rewrites the NV index,
and a token sealed against the old contents can never unseal again. So run
`setup-autounlock` after a rebuild; between changes the prediction is identical,
`make-policy` skips the write, and the volume unseals unattended.

`setup-autounlock` is the single entry point; it reads the machine's state and
does only what that state allows. Exit codes: `0` done, `3` enable Secure Boot in
firmware and re-run, `4` clear the PK in firmware, `5` target is not LUKS, `7` no
UEFI, `8` the policy does not cover PCR 4 + 7 (it prints which PCRs it has).
`--dry-run` prints the plan without changing anything.

After a **firmware or `dbx` update** PCR 7 moves, and after a **TPM clear** the
SRK changes — either way the sealed blob stops unsealing and the next boot asks
for the passphrase. That is expected, not a failure: run `setup-autounlock` to
refresh the policy and reseal. The passphrase keyslot is the only recovery path;
there is no recovery key.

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

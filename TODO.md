# TODO

The flake migration is complete: `flake.nix` is the only entry point (the root
`default.nix` is deleted), all three hosts build, and `nix flake check` is
green. `AGENTS.md` documents the current design; the history is in git.

Secure Boot + TPM auto-unlock is done and verified end to end on `rig`
(install → enroll keys → enable Secure Boot → `setup-autounlock` → boots
unattended). What remains is firmware hardening, the two machines that have not
been through the flow yet, and the repo-wide items below.

## Unfinished

- [ ] **Manual firmware hardening — every host.** Not scriptable; firmware and
  physical controls, done once per machine while in setup. Record the admin
  password out of band (it is the one secret in the chain: without it there is
  no setup mode, so no reinstall and no Secure Boot recovery).

  | Step | Where |
  | --- | --- |
  | UEFI administrator password | firmware |
  | Disable USB / external boot outright | firmware — blocks "boot my own OS, show a fake passphrase prompt". Disable it, do not merely order it last: an absent internal disk falls through to the next entry |
  | One-time boot menu (F12/F11/F8/Esc) | firmware — usually *not* covered by the admin password. Require the password for it, or disable it; a fixed boot order is meaningless while this is open |
  | Fixed boot order, internal disk first | firmware |
  | Disable network boot / PXE | firmware |
  | Pre-boot DMA protection | firmware — `fw` only (Thunderbolt) |
  | Thunderbolt security level (`dponly` or user auth) | firmware — `fw` only |
  | Disable BIOS downgrade | firmware |

- [ ] **`fw`: run the install flow.** Reinstall through `setupnixos`, then
  `setup-autounlock` (enroll keys, enable Secure Boot, seal), and confirm an
  unattended boot. Note the BIOS version in the commit or the hardening pass.

- [ ] **`nuc`: reinstall with LUKS.** `hosts/nuc.nix` already sets the disk id and
  gets LUKS by default; the machine is still on the legacy `default.nix` path, so
  its `autoUpgrade` fails hard and it stays on its current generation. Needs a
  monitor and keyboard for the install and the LUKS passphrase, then the same
  `setupnixos` → `setup-autounlock` flow. Recovery posture is physical only (USB
  KVM): no initrd SSH, so if the TPM stops unsealing it waits at a prompt nobody
  can see.

- [ ] **`fw`: `boot.kernelParams = [ "intel_iommu=on" "iommu=pt" ]`.** Pairs with
  the firmware's pre-boot DMA protection; `hosts/fw.nix`.

- [ ] **Move the tests into the flake.** `tests/` at the workspace root,
  `hosts/testing/` (absorbs `components/test/testvm.nix`, all `installconfig.*`
  toggles on), `nixosConfigurations.testing`, and `checks.{sanity,impermanence}`;
  drop the `nix-build ./components/test/...` entry points. This also lets the
  tests use the flake's own inputs (nixpkgs, impermanence) instead of
  `fetchTarball` / deriving pins from `flake.lock`.

- [ ] **Set `system.stateVersion`.** Unset on every host (warns, defaults to
  26.11). It changes stateful defaults, so it needs a deliberate value per host.

- [ ] **Understand `flake.lock` and what it means for updates.** Learn/verify,
  then write it up (README or `AGENTS.md`). Questions to answer:

  - What does `nixos-rebuild --flake …#host` do *without* `--refresh` (honours
    the lock, so nothing moves) vs *with* it (re-resolves every input)?
  - `system.autoUpgrade` and `nixos-update` pass `--refresh`: what exactly gets
    rewritten in `flake.lock` on a host that has no local checkout?
  - How do `nixpkgs` (branch ref) and `nixpkgs-channel` (tarball) stay in
    lockstep, and what are the consequences if only one advances?
  - What does `inputs.nixpkgs.follows` on `disko`/`impermanence` mean across a
    bump, and when is `nix flake update disko impermanence` also needed?
  - How to inspect and roll back: `nix flake metadata`, `nix flake show`,
    `git revert` of a lock-only commit, or pinning an input to a rev.
  - What is safe to do from a host (autoUpgrade) vs. what should be done in a
    checkout and pushed (release-branch moves).

## Notes for the remaining work

- Validate every change: `nix fmt`, `nix flake check --no-build`, and the
  harnesses (`nix-build ./components/test/test_{sanity,impermanence,tpm_unlock}.nix`).
- Secrets live in `/nix/secrets`; the `authorizedKeys` in `hosts/common.nix` are
  off-limits.
- Release-branch moves are now `inputs.nixpkgs.url` edits + `nix flake update`
  (`nixos-upgrade-branch` is gone). `nixpkgs-channel` must stay on the same rev
  as `nixpkgs`.
- Machine-local config from each host's old `/etc/nixos/configuration.nix` is
  merged into `hosts/<name>.nix`; the `hosts/imported/` copies were deleted.
- **Auto-unlock maintenance** is documented in `README.md` (§System maintenance):
  what to do after a firmware or `dbx` update, and what the exit codes mean.
  `setup-autounlock` refuses to seal (exit 8) when the policy covers less than
  PCR 4 + 7, and `/var/lib/pcrlock.d` (the PCR 4 predictions, written only by
  `lzbt`) is persisted and seeded by `setupnixos`.
- Firmware facts gathered so far: `nuc` = NUC8v5PNK, AMI 5.13, TPM 2.0, no
  Thunderbolt; `rig` and `fw` still to be recorded.
- Unverified on hardware: that a firmware or `dbx` update costs exactly one
  passphrase prompt and `setup-autounlock` then reseals cleanly. Confirm at the
  next `fwupd` update (or by moving PCR 7 deliberately) and adjust `README.md` if
  it behaves differently.

# AGENTS.md

Guidance for AI coding agents (and humans) working in this repository. This file is
tool-agnostic and is loaded automatically by agents that understand `AGENTS.md`.

## What this repo is

A modular **NixOS system configuration** for personal machines, plus an installer
image and standalone embedded/SBC images. It is *not* an application codebase:
"source" is Nix modules, and the main "build" is evaluating/rebuilding a NixOS system.

Intent: keep per-feature configuration small and composable, toggled through a shared
`installconfig.*` option namespace, and pin host behavior by `networking.hostName`.

Read [`README.md`](./README.md) for the user-facing install/maintenance instructions.

After any refactor, update this file to reflect it.

## Repository map

| Path | What it is / when you touch it |
| --- | --- |
| `hosts/common.nix` | Shared slab, imported by **`flake.nix`'s `mkHost`** (not by the host modules): `nixpkgs.config` (`allowUnfree`, `android_sdk.accept_license`), `nixpkgs.hostPlatform`, the `ashwin` user via `installconfig.users`, the `authorizedKeys` list (user + initrd ssh), and the `/boot` + `/nix` assertion. |
| `hosts/<name>.nix` | Per-host module (`nuc.nix`, `rig.nix`, `fw.nix`): that machine's `installconfig.*` toggles (including `hardware.disk.id`) and host-specific services. Plain config — no `mkIf (networking.hostName == …)` guard, because `mkHost` imports only the matching host module. |
| `components/default.nix` | Aggregates `base.nix`, `users.nix`, `workstation.nix`, `custompackages/`, `hardware/`, `packageconfig/`. **Register new component dirs here.** |
| `components/base.nix` | Baseline system: boot, `resolved` DNS, timezone, `autoUpgrade`, openssh, tailscale, git, tmux, `mutableUsers = false`. |
| `components/workstation.nix` | Desktop extras behind `installconfig.workstationComponents` (GNOME, flatpak, chromium, graphics, qmk, steam-hw, spice). |
| `components/hardware/` | GPU drivers (`gpu.nix`: `installconfig.hardware.gpu`, list of `intel`/`amd`), CPU (`cpu.nix`: `installconfig.hardware.cpu`, single `intel`/`amd`), disk + partitioning (`disk.nix`: the `installconfig.hardware.disk.{id,systemluks}` options, the disko GPT/filesystems/swap/LUKS config, and the impermanence tmpfs root; disko generates `fileSystems`/`swapDevices`/`boot.initrd.luks.devices`), `fwupd`, `fstrim`, the Secure Boot boot path (`lanzaboote.nix`: lanzaboote installed through `boot.loader.external`, one signed UKI per generation, boot menu editor off, `configurationLimit = 4`, `pkiBundle = /var/lib/sbctl`, and the `/var/lib/sbctl` persistence — measured boot is a separate package, `components/custompackages/tpm-unlock/`), host-platform config (`hostplatform.nix`: EFI variable access, aarch64 binfmt emulation on x86_64), printing/scanning. Registered in `components/hardware/default.nix`. |
| `components/packageconfig/` | One module per service/tool area (git, nix, gnome, firefox, chromium, code-server, ollama, tailscale, libvirt, waydroid, nginx, sudo, ...). `tailscale.nix` is only the daemon's impermanence (`/var/lib/tailscale` bind mount + tmpfiles rule); certificate provisioning is a separate package. Registered in `components/packageconfig/default.nix`. |
| `components/custompackages/` | Software this repo **provides**, as opposed to `packageconfig/` which only configures packages nixpkgs ships. Each module owns (or extends) a `services.<name>`/`programs.<name>` namespace and is enabled by a host setting that option (see the custom package convention below). Members: `audio-sink.nix` (`services.audiosink.enable`, ROC-over-PipeWire receiver), `tailscale-cert.nix` (the `services.tailscale.provisionCert` option: the `tailscale-cert-sync` oneshot+timer, the `tailscalecert` group, the `/nix/managed-state` cert path default, the nginx glue — group membership plus `after`/`requires` — and the `code-server-proxy`/`ollama-proxy` vhosts that publish those services over the cert), `tpm-unlock/default.nix` (measured boot: `boot.lanzaboote.measuredBoot` on with `pcrs = [ 4 7 ]`, `pcrlockPolicy = /nix/managed-state/var/lib/systemd/pcrlock.json`, the `/var/lib/pcrlock.d` persistence, and the `setup-autounlock` command with its script — gated on `boot.lanzaboote.enable`, since `lzbt` writes the PCR 4 predictions), `authproxy/` (`services.authproxy.enable`: a loopback egress proxy that injects API credentials — one generated nginx vhost per remote, the `auth.js` njs guard, the generated `remotes.json`, and the `<name>.localhost` hosts entries; the upstream leg is always https with `proxy_ssl_verify`, there is deliberately no cleartext option), `code-server-banner/` (the login banner printed from `environment.interactiveShellInit` in the service user's ssh sessions — resolves the tailnet FQDN from `tailscale status` at login, so a late VPN or a rename cannot leave a stale URL, and reads the password out of the `config.yaml` the unit writes; everything else is derived from `services.code-server`; it is gated on that service and `services.tailscale`, and has no option of its own), and `cli/` (custom commands on `$PATH`). Registered in `components/custompackages/default.nix`. |
| `components/custompackages/cli/` | Custom CLI commands, installed on `$PATH` (`nixos-update`, `prune-generations`, `audit-nix-state`, `ssh-forward`, `ssh-keepalive`, `reboot-to-firmware`, `debug-kernel-interrupts`, `buildvm`, `fw-setchargelimit`, `goose-session`). Long-form script bodies live beside the module (`setup-autounlock.sh`, `buildvm.sh`, `goose-session.sh`, `audit-nix-state.sh`, `prune-generations.sh`). `prune-generations [n]` prunes the profile to `n` generations (default 3) while always keeping the booted and the current one (a target below that pair is raised to it), deleting the oldest of the rest; the default leaves room for an upgrade's own generation as the fourth of lanzaboote's four ESP slots. Its `--profile`/`--booted`/`--current` options exist only for the harness; it is exposed as `system.build.pruneGenerations` for the auto-upgrade unit. `audit-nix-state` reports persisted paths whose live counterpart is missing — data left behind by a persistence rule that no longer exists — and exits 1 when it finds any, so it can gate a maintenance script; `--root`/`--sys-root` point it at an offline mount. `goose-session` opens the goose session named after the working directory's physical path (`<dirname>-<sha256 prefix>`), resuming it (with its history) if it exists and creating it otherwise. |
| `components/test/` | VM-based tests: `test-sanity.nix`, `test-impermanence.nix`, `test-tpm-unlock.nix`, `test-authproxy.nix`, `test-goose-session.nix`, `test-code-server-banner.nix`, `test-audit-nix-state.nix`, `test-prune-generations.nix`, and `testvm.nix` — a synthetic `testing` host that imports `components/` (not `hosts/`) and pulls the impermanence, disko and lanzaboote modules from `flake.lock` (see below). lzbt is not in nixpkgs, so the VM stubs `boot.lanzaboote.package`: qemu boots with `-kernel` and never runs the install hook. |
| `components/users.nix` | Declares users + impermanence persistence + admin groups via `installconfig.users.<name>` (suboptions: `fullname`, `passprefix`, `isAdmin`, `persist`). e.g. `installconfig.users.ashwin = { isAdmin = true; };`. Admin users also join `vpnwrap` when `services.vpnwrap.provisioner` is enabled — the provisioner's socket is group-owned and its module never adds users. |
| `installer/` | `installer-image.nix` builds the install ISO and the one-shot `setupnixos <host>` helper: `disko --mode destroy,format,mount --flake github:ashwinvbs/nixconfig#<host>` (layout from `components/hardware/disk.nix`; LUKS passphrase prompted by disko) → `sbctl create-keys` in the target (lzbt refuses unsigned artifacts, and `nixos-install` runs the bootloader hook chrooted), copied to `/nix/state/var/lib/sbctl` because `/` is a tmpfs at boot → `nixos-install --no-root-passwd --no-channel-copy --flake …#<host>` → the pcrlock components that hook wrote (`/var/lib/pcrlock.d/630-bootloader.pcrlock.d`, `635-lanzaboote.pcrlock.d`) copied to `/nix/state/var/lib/pcrlock.d`, because only `lzbt` writes them and it does not run again until the first rebuild → runs the generated `system.build.setupPasswords` (from `components/users.nix`; one prompt per `installconfig.users` entry, empty input skips). The script body lives in `installer/setupnixos.sh` (wired up by `installer-image.nix`). |
| `embedded/raspi4/`, `embedded/pinephone/` | Standalone flakes for SBC targets. |
| `.github/workflows/` | `flake-lock.yml`: daily (and on demand) `nix flake update`, an **evaluate-only** check of every host in `nixosConfigurations`, then a commit and push of `flake.lock` only if that passed. It builds nothing — `nix eval` on each host's toplevel drvPath covers options, types, merge conflicts and `assertions`, not build failures. |
| `flake.nix` | The single entry point. Defines the `flakeRef` constant (`github:ashwinvbs/nixconfig`), handed to modules via `specialArgs`. `nixosConfigurations.{nuc,rig,fw}` built by `mkHost` = `[ ./components ./hosts/common.nix ./hosts/<host>.nix disko.nixosModules.disko impermanence.nixosModules.impermanence lanzaboote.nixosModules.lanzaboote vpnwrap.nixosModules.vpn-provisioner { … } ]`, where the inline module pins `networking.hostName` and `programs.command-not-found.dbPath`. Plus the `formatter` (`nixfmt-tree`). Inputs: nixpkgs `nixos-26.11` (pinned, `flake.lock` committed), `impermanence` (imported by `mkHost`; `inputs.nixpkgs.follows = "nixpkgs"`), `disko` (its `nixosModules.disko`; nixpkgs follows), `lanzaboote` (its `nixosModules.lanzaboote`, imported by `mkHost`; nixpkgs follows; not in nixpkgs 26.11), `nixpkgs-channel` (`flake = false`, supplies only `programs.sqlite`, which does not exist in the nixpkgs git tree), `nixpkgs-unstable` (exposed to host modules as `pkgsUnstable`, currently only for nuc's `goose-cli`), and `vpnwrap` (`github:ashwinvbs/vpnwrap`; its `nixosModules.vpn-provisioner` is imported by `mkHost` and inert until a host enables `services.vpnwrap.provisioner`, and its packages are handed to host modules as `vpnwrapPkgs` — the command nuc and fw install). |

## How a host is assembled

1. `nixos-rebuild --flake …#<host>` (or `nixos-install --flake …#<host>`) evaluates
   `nixosConfigurations.<host>` = `mkHost` in `flake.nix`, which is the module list
   `[ ./components ./hosts { networking.hostName = <host>; … } ]`.
1. `components/default.nix` pulls in base/workstation/custompackages/hardware/packageconfig;
   `hosts/common.nix` (imported by `mkHost`) holds the shared `nixpkgs` slab, the
   `ashwin` user, the `authorizedKeys`, and the `/boot` + `/nix` assertion.
1. `hosts/<name>.nix` is imported **only** for that host, so it needs no
   `networking.hostName` guard; feature toggles come from `installconfig.*`.
1. `mkHost`'s inline module also pins `nixpkgs.config` (`allowUnfree`,
   `android_sdk.accept_license`) and `programs.command-not-found.dbPath`. It is
   **real-hosts-only** on purpose: `runNixOSTest` supplies its own `pkgs` to nodes, which
   makes the `nixpkgs.*` options read-only.

`hostnames` in `flake.nix` is the list of hosts that exist; a new `hosts/<name>.nix` that is
not added there is simply never evaluated.

Known hostnames (one `hosts/<name>.nix` module each):

| `networking.hostName` | Applied config |
| --- | --- |
| `nuc` | `installconfig.hardware.cpu = "intel"`, `gpu = [ "intel" ]`; `tailscale.provisionCert`, `code-server`, `nginx`; `services.vpnwrap.provisioner` (the `pia` provider, secrets in `/nix/secrets/vpn-provisioner`) and the `vpnwrap` command |
| `rig` | `installconfig.hardware.cpu = "amd"`, `gpu = [ "amd" ]` + `installconfig.workstationComponents`; `nixpkgs.config.rocmSupport`, `ollama`/`nginx`/`tailscale.provisionCert`, sleep/suspend targets disabled |
| `fw` | `installconfig.hardware.cpu = "intel"`, `gpu = [ "intel" ]` + `installconfig.workstationComponents` (Framework kernel params + udev rule, `acpilight`); `services.vpnwrap.provisioner` (the `pia` provider, secrets in `/nix/secrets/vpn-provisioner`) and the `vpnwrap` command |
| `testing` | Test host, defined in `components/test/testvm.nix` (not a `hosts/` module) |

## The component convention (important)

Every feature module follows the same shape:

```nix
{ config, lib, pkgs, ... }:
{
  options.installconfig.<feature> = lib.mkEnableOption "short description";

  config = lib.mkIf config.installconfig.<feature> {
    # actual NixOS config
  };
}
```

Rules and conventions:

- **Always gate feature config behind an `installconfig.*` option**; rarely enable
  things unconditionally. Use `lib.mkIf` for one toggle and `lib.mkMerge` when a module
  reacts to several (see `components/packageconfig/devtools.nix`,
  `misc-impermanence.nix`).
- Use `lib.mkDefault` / `lib.mkForce` deliberately when another layer may also set the
  same option (see `base.nix`, `workstation.nix`).
- **Register the module** by adding its path to the `imports` list in the relevant
  `default.nix` (e.g. `components/packageconfig/default.nix`). A module that is not
  imported does nothing.

### The custom package convention (important)

`components/custompackages/` is for modules that *ship* software rather than configure
someone else's. They follow the shape of a third-party NixOS module instead of the
`installconfig.*` shape:

```nix
{ config, lib, pkgs, ... }:
{
  options.services.<name>.enable = lib.mkEnableOption "short description";

  config = lib.mkIf config.services.<name>.enable {
    # actual NixOS config
  };
}
```

Rules:

- **Own namespace.** A custom package declares `services.<name>.*` (or
  `programs.<name>.*`), never `installconfig.<name>`. It should look like the module it
  would be if it were published; hosts opt in with `services.<name>.enable = true;`.
  `installconfig.*` stays reserved for toggles over *this* repo's baseline. The one
  exception is `code-server-banner/`: it only decorates code-server over the tailnet, so
  it declares no option and follows `services.code-server.enable` +
  `services.tailscale.enable` rather than adding a second switch for one feature.
- **Authored artifacts travel with the module** (njs/JS, shell scripts, generated config),
  referenced relative to it (`${./auth.js}`), so the directory is self-contained.
- **Register it** in `components/custompackages/default.nix`.
- A custom package that is a long-running service with its own endpoints belongs here; a
  CLI utility that only lands on `$PATH` belongs in `components/custompackages/cli/`.
- **Move the dependent *bits*, not the dependent modules.** `tailscale-cert.nix` owns
  `services.tailscale.provisionCert` and everything that is only about serving that
  certificate: the sync unit, the group, the path default, and the TLS vhosts that
  publish a service over it. A service that needs the certificate keeps the rest of its
  configuration in `packageconfig/` and contributes only its vhost, so
  `code-server.nix`/`ollama.nix` stay in `packageconfig/` while their
  `code-server-proxy`/`ollama-proxy` vhosts live here. Nothing outside
  `custompackages/` references `provisionCert`.

### Full list of `installconfig.*` options

| Option | Module |
| --- | --- |
| `installconfig.workstationComponents` | `components/workstation.nix` |
| `installconfig.impermanence.enable` | `components/packageconfig/default.nix` (default: `true`) |
| `installconfig.impermanence.retainLogs` | `components/packageconfig/default.nix` |
| `installconfig.hardware.gpu` | `components/hardware/gpu.nix` |
| `installconfig.hardware.cpu` | `components/hardware/cpu.nix` |
| `installconfig.devtools` | `components/packageconfig/devtools.nix` |
| `installconfig.godotdev` | `components/packageconfig/devtools.nix` |
| `installconfig.enableVirtualCamera` | `components/packageconfig/virtual-camera.nix` |
| `installconfig.users` | `components/users.nix` |
| `installconfig.hardware.disk.id` | `components/hardware/disk.nix` |
| `installconfig.hardware.disk.systemluks` | `components/hardware/disk.nix` (default `true`) |

Not `installconfig.*` (custom packages expose their own namespace):

| Option | Module |
| --- | --- |
| `services.audiosink.enable` | `components/custompackages/audio-sink.nix` |
| `services.vpnwrap.provisioner.*` | the `vpnwrap` flake input's module (imported by `mkHost`); enabled by nuc and fw |

Style: option names are **camelCase** (no underscores), matching upstream NixOS
conventions; brand/acronym tokens stay lowercase and unsplit (`devtools`, `godotdev`,
and enum values like `intel`/`amd` in `installconfig.hardware.gpu`). Grouping is still split:
GPU options live under `installconfig.hardware.*`, everything else is flat. File and
directory names use dashes, never underscores (`code-server.nix`, `tpm-unlock/`,
`test-tpm-unlock.nix`) — both characters are equally portable, so this is house style
rather than a POSIX rule. Don't rename
options without updating every call site — `hosts/common.nix`, `hosts/<name>.nix`,
`components/test/testvm.nix`,
and the embedded flakes (`embedded/raspi4/flake.nix` uses `services.audiosink.enable`).

## Common tasks

- **Format:** `nix fmt` (uses `nixfmt-tree`).
- **Validate:** run the harness(es) below — `nix-build ./components/test/test-<name>.nix`.
- **Add a service/tool:** create `components/packageconfig/<name>.nix` in the module
  shape above and add it to `components/packageconfig/default.nix`. If it ships its own
  code/artifacts or owns a `services.<name>` option, it is a custom package — put it in
  `components/custompackages/` instead.
- **Add hardware support:** create `components/hardware/<name>.nix` and add it to
  `components/hardware/default.nix`.
- **Add a host:** create `hosts/<name>.nix` (plain config, no guard, no `common.nix`
  import — `mkHost` supplies it), add `<name>` to the `hostnames` list in `flake.nix`, and
  set `installconfig.hardware.disk.id` in the host module — `components/hardware/disk.nix`
  is the only source of `/boot`, `/nix` and swap, and `hosts/common.nix` asserts it.
- **Bump nixpkgs:** `nix flake update` (bumps `nixpkgs` and `nixpkgs-channel` together —
  they must stay on the same rev), then `nix fmt` and the test harnesses. The
  `flake-lock` workflow does the update daily on a runner: same `nix flake update`,
  an evaluate-only check of every host, and the commit only if that passed. It builds
  nothing, so a build break (vpnwrap under a newer rustc, say) still surfaces on the
  host, which then stays on its current generation.
- **Add a custom command:** add a `pkgs.writeShellApplication` in
  `components/custompackages/cli/default.nix` and include it in
  `environment.systemPackages`.

## Build / test harnesses

Run the harness(es) covering what you changed; the `Notes` column says what each one
asserts.

| Harness | Command | Notes |
| --- | --- | --- |
| Format | `nix fmt` | `nixfmt-tree` from `flake.nix`. |
| Quick VM | `buildvm [--run] [path]` | Builds a throwaway VM from a config file or a dir containing `default.nix` (defaults to `.`). The build runs in the config's directory and leaves `result` there; the VM starts only with `--run`. |
| Sanity Test | `nix-build ./components/test/test-sanity.nix` | `runNixOSTest`; expects `google-chrome-stable`. Pins nixpkgs `nixos-26.11`. |
| TPM auto-unlock | `nix-build ./components/test/test-tpm-unlock.nix` | `runNixOSTest` with `virtualisation.tpm.enable` (swtpm). Runs `components/custompackages/tpm-unlock/setup-autounlock.sh` against a loopback LUKS volume: one token enrolled, passphrase slot untouched, re-sealing idempotent, `--dry-run` inert, wipe removes the token, bad passphrase rejected before the header is touched. It does **not** assert that the TPM actually unseals (swtpm's policy-session handling is unreliable under qemu) — confirm that on hardware at first boot |
| authproxy | `nix-build ./components/test/test-authproxy.nix` | `runNixOSTest` with a TLS mock upstream (a throwaway CA added through `security.pki.certificateFiles`, so `proxy_ssl_verify` is exercised); imports the authproxy module directly rather than `testvm.nix`. Asserts credential injection, `Host` rewrite, path/query preservation, client-credential stripping, `421` for unknown hosts, `500` with the upstream never contacted for an unreadable or newline-bearing token, `502` for a dead upstream, `3xx` pass-through, chunked streaming, and an access log with neither the query string nor the token. |
| Impermanence Test | `nix-build ./components/test/test-impermanence.nix` | `runNixOSTest`; two nodes (impermanence on vs off); asserts owner/group/mode of every persisted directory match. On the reference node each directory must be created by its owning service/client app (`mkdir` forbidden). Pins nixpkgs `nixos-26.11`. |
| goose-session | `nix-build ./components/test/test-goose-session.nix` | Build-time check (no VM): builds the real wrapper from `components/custompackages/cli` and runs it against a stub `goose` that keeps a session list in a temp dir. Asserts the name is derived from the physical path (a symlink to a directory resumes the same session, another directory gets its own), that an unknown name is created with `--name`, and that a known name is resumed with `--resume --name --history`. |
| code-server banner | `nix-build ./components/test/test-code-server-banner.nix` | Build-time check (no VM): evaluates `components/custompackages/code-server-banner` (twice — with and without the https vhost) and runs the resulting banner against a stub `tailscale`. Asserts a named node yields `https://<tailnet name>/` with the trailing dot stripped, the name is used regardless of `BackendState`, a nameless status falls back to `http://<hostname>:<port>` (as do a missing binary and the no-vhost instance), a missing `config.yaml` degrades instead of failing the login, the shell init is sourced directly to prove it stays silent without `$SSH_CONNECTION` or for another user, and neither the package nor the shell init exists without tailscale or without code-server. |
| prune-generations | `nix-build ./components/test/test-prune-generations.nix` | Build-time check (no VM, no root): builds the real wrapper from `components/custompackages/cli` and runs it against a fixture profile via `--profile`/`--booted`/`--current`, with `NIX_STATE_DIR`/`NIX_LOG_DIR` inside the build. Asserts, at the default `n`, that three generations are left alone, four drop exactly the oldest deletable one, five drop two, the booted and current generations are never deleted wherever they sit, and a booted system with no generation link prunes nothing; then that `n = 1` keeps the booted + current pair when they differ but prunes to one when they are the same, and that a non-numeric, zero, repeated or unknown argument exits 2. |
| audit-nix-state | `nix-build ./components/test/test-audit-nix-state.nix` | Build-time check (no VM, no root): builds the real wrapper from `components/custompackages/cli` and runs it against a fixture tree via `--root`/`--sys-root`, where a live path is simulated as impermanence does it (a hard link, or a symlink resolved by `stat -L`). Asserts a fully live tree exits 0, a stale subtree is reported at its topmost entry while `--all` walks into it, an exempt path is ignored without making its ancestors look stale, a partly live directory reports only its stale branch, and a missing root or unknown argument exits 2. |
| Base VM for test | `nix-build '<nixpkgs/nixos>' -A vm -I nixpkgs=channel:nixos-26.11 -I nixos-config=./components/test/testvm.nix` | Boots the full config with all `installconfig.*` toggles on (see the coverage contract below). |
| Build a host (flake) | `nix build .#nixosConfigurations.<host>.config.system.build.toplevel` | Evaluates the same modules with `networking.hostName` pinned; does not touch the running system. |
| Installer ISO | `nix-build '<nixpkgs/nixos>' -A config.system.build.isoImage -I nixos-config=installer/installer-image.nix` | Produces the install medium. |
| Embedded images | `nix build ./embedded/raspi4` (and `./embedded/pinephone`) | Independent flakes; `pinephone` also exposes a `nix run ./embedded/pinephone#vm` app. |

### `components/test/testvm.nix` — coverage contract

`testvm.nix` exists to give **full code coverage of everything under `./components`**:
it must enable *every* `installconfig.*` option, every `services.<name>` option of a
custom package, and turn on every upstream option that
gates component config (e.g. `services.printing`, `hardware.sane`,
`virtualisation.waydroid`, `networking.networkmanager`), so that each module's
`lib.mkIf` branch is actually evaluated. **When you add a component, option, or
`lib.mkIf` gate, add the matching toggle to `testvm.nix`** — an un-toggled branch is
untested config.

Deliberately untested (documented exceptions):

- **ssh-in-initrd is not tested** — `boot.initrd.network.ssh.enable` is *not* set, because
  enabling it forces `networking.networkmanager.enable = lib.mkForce false`
  (see `components/packageconfig/initrd-ssh.nix`). **NetworkManager coverage is
  prioritized over ssh-in-initrd.** Thus `initrd-ssh.nix` is only exercised by a host
  that actually enables initrd SSH (no current machine does).
- **`!installconfig.workstationComponents` branches** (`autoupgrade.nix`) and the
  `networking.hostName`-specific blocks in `hosts/*.nix` (`nuc`/`rig`/`fw`) cannot both be
  covered by a single test host, since `testvm.nix` pins `workstationComponents = true` and
  `hostName = "testing"`.

Maintenance commands available on configured hosts: `nixos-update`, `prune-generations`, `audit-nix-state`,
`reboot-to-firmware`, `ssh-forward`, `ssh-keepalive`, `debug-kernel-interrupts`,
`buildvm`, `fw-setchargelimit`, `goose-session`.

## Gotchas

- **The flake is the only path.** The old `builtins.fetchGit` + generated
  `/etc/nixos/configuration.nix` path was removed with the root `default.nix`. A machine
  still on that path must be switched over once with
  `nixos-rebuild switch --flake github:ashwinvbs/nixconfig#<host>`; until then its
  `autoUpgrade` fails with a hard eval error and it stays on its current generation.
- **External modules come from flake inputs.** `flake.nix`'s `mkHost` imports
  `inputs.impermanence.nixosModules.impermanence`; `components/` does **not** import it,
  even though it uses `environment.persistence` (see the note in
  `components/packageconfig/default.nix`). The test harness (a plain `nix-build`, no flake
  in scope) derives the *same* pin from `flake.lock` in `components/test/testvm.nix`
  (`fetchTarball` of the locked rev, content-addressed by `narHash`), so there is no
  duplicate rev/hash to maintain. Add new external modules the same way — never a bare
  unpinned `builtins.fetchTarball` inside `components/` for host config.
- **Lockfile, not channels, drives hosts.** `system.autoUpgrade.flake` runs
  `nixos-rebuild … --refresh --flake github:ashwinvbs/nixconfig#<host>` daily, so hosts
  follow the default branch; `--refresh` re-fetches the repo but does not move inputs,
  so package versions change only when `flake.lock` is bumped and pushed. Tests and
  embedded targets pin their own nixpkgs (`fetchTarball` `nixos-26.11` / their own
  flakes) and are unaffected by the root `flake.lock`.
- **`nixpkgs.config`/`hostPlatform` live in `hosts/common.nix`**, so they apply to every
  real host. A `runNixOSTest` node must not import that module: the harness supplies its
  own `pkgs`, which makes the `nixpkgs.*` options read-only (`testvm.nix` imports
  `components/` only for this reason).
- **`users.mutableUsers = false`** (`base.nix`). User passwords come from
  `/nix/secrets/<passprefix>_pass.txt` (see `components/users.nix`); interactive
  `passwd` changes will not persist.
- **Impermanence.** Root is a tmpfs (`size=8G`) when `installconfig.impermanence.enable`
  is set; persistent state lives under `/nix/state`. Anything that must survive a reboot
  (service state dirs, user files) must be added to `environment.persistence."/nix/state"`.
  `/etc/nixos` is deliberately **not** persisted — the flake is the only source of truth,
  and NixOS recreates the directory empty on every boot. State that is written straight to
  the persistent volume instead of being bind-mounted from `/nix/state` lives under
  `/nix/managed-state`, with the tool pointed at that path: it holds `pcrlock.json` (which
  *cannot* be a bind mount — `systemd-pcrlock` replaces it with `rename()`), plus the SSH
  host keys and the tailscale certificates (moved there only to avoid a mount; both have a
  module option that names the path). Keep `/nix/state` for impermanence's tree.
- **lanzaboote cannot install unsigned artifacts.** `lzbt` fails without
  `/var/lib/sbctl/keys/db/db.{pem,key}`, and both `nixos-install` (which runs the hook
  chrooted) and every `nixos-rebuild` go through it. `setupnixos.sh` creates the keys
  before installing; a rebuild on a machine whose keys are missing fails at the
  bootloader step and stays on its current generation. The keys are used on **every**
  rebuild, not just at enrollment, so losing them means re-creating and re-enrolling from
  UEFI setup mode.
- **TPM unsealing is a separate package** (`components/custompackages/tpm-unlock/`), which
  owns `boot.lanzaboote.measuredBoot`. It is only meaningful with lanzaboote enabled:
  `lzbt` is what writes the PCR 4 predictions. `/var/lib/pcrlock.d` is persisted for the
  630/635 pcrlock components (the PCR 4 predictions, written only by `lzbt`). The policy
  itself lives at
  `/nix/managed-state/var/lib/systemd/pcrlock.json` (`measuredBoot.pcrlockPolicy`), **not**
  under `/var/lib/systemd`: it is the only record of the TPM NV index and the sealed
  recovery PIN, so it must survive reboots, but impermanence can only persist a single file
  as a bind mount and `systemd-pcrlock` rewrites the policy with an atomic `rename()`, which
  fails with `EBUSY` on a mountpoint. `/var/lib/systemd` stays unpersisted —
  `tpm2-srk-public-key.*` are copies of a public key. Any policy change (a rebuild that
  adds a UKI changes the PCR 4 alternative set; a firmware or `dbx` update moves PCR 7)
  rewrites the NV index, and a token sealed against the old contents can never unseal
  again, so `setup-autounlock` must be re-run; between changes the prediction is identical,
  `make-policy` skips the write, and the volume unseals unattended. A TPM clear changes the
  SRK and no config can recover from it — the passphrase keyslot is the only way in.
- **`/var/lib/pcrlock.d` is seeded at install.** The install hook runs `lzbt` chrooted, so
  the components it writes land on the target's tmpfs root; `setupnixos.sh` copies them to
  `/nix/state/var/lib/pcrlock.d`. Without that copy nothing recreates them until a rebuild,
  and pcrlock silently drops PCR 4 from the policy.
- **nginx directive order in `services.nginx`.** `appendHttpConfig` is emitted *after*
  the generated `server` blocks, so anything nginx resolves at parse time — `log_format`,
  and the `js_import`/`upstream` blocks the vhosts reference — must go in
  `commonHttpConfig`, which is emitted before them. `js_access` is also rejected in
  `server` context by this njs build; put it in the location.
- **njs failures must call `r.return()`.** An uncaught exception from an njs variable
  handler does not produce `500` — nginx logs it and carries on with an empty value, which
  would forward the request unauthenticated. `components/custompackages/authproxy/auth.js`
  therefore runs in `js_access` and finalizes the request itself; the VM test pins it.
- **Four ESP slots, and only the upgrade prunes generations.** lanzaboote keeps one UKI
  per generation and systemd-pcrlock refuses more than four (lanzaboote asserts
  `configurationLimit ∈ 1..4` while measured boot is on), so the profile must hold at most
  three generations before an upgrade adds the fourth. `prune-generations` — run by
  `nixos-update` and as `nixos-upgrade.service`'s `preStart`, at the default `n = 3` — prunes
  down to `n` while keeping the booted and current generations, deleting the oldest of the
  rest. The
  periodic GC must **not** prune generations (`nix.gc.options = ""`): an age-based
  `--delete-older-than` protects only the *current* generation, so it deleted the booted
  one's link, lzbt then had nothing to protect, the booted UKI was dropped from the ESP,
  pcrlock lost PCR 4 and every following upgrade failed at the bootloader step.
- **The ESP is 2G.** Changing the partition layout needs a reinstall — part1 sits before
  swap and `/nix`, so it cannot be grown in place. `disko` only runs at install time, so
  nothing reads this at runtime.
- **Secrets** live in `/nix/secrets/` (on the persistent `/nix` volume — no
  persistence plumbing needed). The directory is deliberately service-agnostic:
  `root:root`, mode `0711` — traversable by every account, listable by nobody —
  pinned by a `tmpfiles` rule in `components/users.nix`. Access is gated by each
  secret's own mode: `0600 root:root` for root-only, `0640 root:<group>` for a
  service that has to read it (e.g. `root:nginx` for an authproxy token).
  `vpn-provisioner` reads one credential per provider from
  `/nix/secrets/vpn-provisioner/<provider>` (`root:root 0400`; systemd loads it
  as the unit's credential before dropping privileges), so no group needs access
  to the file.

## Safety / do-not

- Do not modify `authorizedKeys` (in `hosts/common.nix`) or anything under `/nix/secrets`.
- `result` and `*.qcow2` are gitignored; `flake.lock` **is** committed.

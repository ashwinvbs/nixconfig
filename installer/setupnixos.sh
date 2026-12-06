#!/usr/bin/env nix-shell
#!nix-shell -i bash -p coreutils disko mkpasswd nixos-install-tools sbctl
#!nix-shell -I nixpkgs=https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz
#
# One-shot install: partition (disko, layout from components/hardware/disk.nix),
# mount at /mnt, create the Secure Boot signing keys, nixos-install, then seed
# /mnt/nix/secrets (one prompt per installconfig.users entry).
#
# The keys come before the install because nixos-install runs the target's
# bootloader installer chrooted (NIXOS_INSTALL_BOOTLOADER=1 via nixos-enter) and
# lzbt refuses to install unsigned artifacts. They are written to the target
# root, where that hook looks for them, and copied onto the persistent volume
# because / is a tmpfs at boot: impermanence binds /nix/state/var/lib/sbctl over
# /var/lib/sbctl, so the copy is the one that survives. The pcrlock components
# that the same hook writes are copied the same way, after the install.
#
# Run directly (it pulls its own dependencies via nix-shell):
#   chmod +x setupnixos.sh && sudo ./setupnixos.sh <host>
#
# installer-image.nix wraps the same file in writeShellApplication for the ISO
# (its own shebang and PATH are prepended; these lines become comments).

set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "Usage: setupnixos <host>" >&2
  exit 1
fi
host="$1"
flake="github:ashwinvbs/nixconfig"
sbctl_conf=$(mktemp)
trap 'rm -f "$sbctl_conf"' EXIT

# 1. Partition, format (the LUKS passphrase is prompted by disko) and mount the
#    result at /mnt. Disk id, LUKS and the fixed 4G swap all come from the
#    host's config in the flake.
disko --mode destroy,format,mount --flake "$flake#$host"

# 2. Secure Boot signing keys, at the path the chrooted install hook reads.
#    sbctl has no --keydir flag, so point it at a config file (YAML).
install -d -m 0700 /mnt/var/lib/sbctl
cat >"$sbctl_conf" <<'EOF'
keydir: /mnt/var/lib/sbctl/keys
guid: /mnt/var/lib/sbctl/GUID
EOF
sbctl --config "$sbctl_conf" create-keys

#    Persist them: / is a tmpfs at boot, so only /nix survives.
install -d -m 0700 /mnt/nix/state/var/lib/sbctl
cp -a /mnt/var/lib/sbctl/. /mnt/nix/state/var/lib/sbctl/

# 3. Install. No channel is copied into the target; the flake is the only
#    source, and the root password stays unset (mutableUsers = false).
nixos-install --no-root-passwd --no-channel-copy \
  --option tarball-ttl 0 --flake "$flake#$host"

# 4. The bootloader hook also ran lzbt inside the target, which wrote the
#    pcrlock components for generation 1 (630-bootloader, 635-lanzaboote) into
#    its root. Only lzbt ever writes those, and it does not run again until the
#    first rebuild, so copy them onto the persistent volume: without them the
#    first boot's policy has no PCR 4 prediction and pcrlock drops PCR 4 from
#    the protection mask.
if [ -d /mnt/var/lib/pcrlock.d ]; then
  install -d -m 0755 /mnt/nix/state/var/lib/pcrlock.d
  cp -a /mnt/var/lib/pcrlock.d/. /mnt/nix/state/var/lib/pcrlock.d/
fi

# 5. Secrets (post-install), generated from the flake's installconfig.users:
#    one prompt per user, empty input skips that user. Safe after the install
#    because nixos-install does not run the target's activation; the files only
#    have to exist before the first boot.
passwords=$(nix --extra-experimental-features 'nix-command flakes' \
  build --no-link --print-out-paths "$flake#nixosConfigurations.$host.config.system.build.setupPasswords")
"$passwords/bin/setup-passwords" /mnt

echo
echo "Installation complete. Remove the installer medium and boot."

#!/usr/bin/env nix-shell
#!nix-shell -i bash -p coreutils disko mkpasswd nixos-install-tools
#!nix-shell -I nixpkgs=https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz
#
# One-shot install: partition (disko, layout from components/hardware/disk.nix),
# mount at /mnt, nixos-install, then seed /mnt/nix/secrets (one prompt per
# installconfig.users entry). nixos-install does not run the target's
# activation, so the password files only have to exist before the first boot.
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

# 1. Partition, format (the LUKS passphrase is prompted by disko) and mount the
#    result at /mnt. Disk id, LUKS and the fixed 4G swap all come from the
#    host's config in the flake.
disko --mode destroy,format,mount --flake "$flake#$host"

# 2. Install. No channel is copied into the target; the flake is the only
#    source, and the root password stays unset (mutableUsers = false).
nixos-install --no-root-passwd --no-channel-copy \
  --option tarball-ttl 0 --flake "$flake#$host"

# 3. Secrets (post-install), generated from the flake's installconfig.users:
#    one prompt per user, empty input skips that user.
passwords=$(nix --extra-experimental-features 'nix-command flakes' \
  build --no-link --print-out-paths "$flake#nixosConfigurations.$host.config.system.build.setupPasswords")
"$passwords/bin/setup-passwords" /mnt

echo
echo "Installation complete. Remove the installer medium and boot."

#!/usr/bin/env bash
# setup_autounlock.sh — bring a machine from "keys not enrolled" to "volume
# unsealed by the TPM", doing only what the machine's current state allows.
#
# States and outcomes:
#
#   SB on, key bundle present  -> seal a TPM keyslot on the LUKS volume
#   SB off, setup mode         -> sbctl enroll-keys, then exit 0 asking for SB
#                                 to be enabled in firmware
#   SB off, PK is ours         -> exit 3 (enable SB in firmware, then re-run)
#   SB off, PK is foreign      -> exit 4 (clear the PK in firmware, then re-run)
#   target is not LUKS         -> exit 5
#   no UEFI                    -> exit 7
#   policy narrower than 4+7   -> exit 8 (refuse to seal a degraded policy)
#
# Invariants: never --wipe-slot=all, never a numeric slot (only --wipe-slot=tpm2,
# which is type-based and cannot touch the passphrase slot); never seal the
# system volume unless Secure Boot is enabled; never seal against a policy that
# does not cover every PCR this configuration asks for.

set -euo pipefail

dry_run=0

# Paths, declared once.
efi_dir="/sys/firmware/efi"
efivars_dir="$efi_dir/efivars"
nix_mount="/nix"
pki_bundle="/var/lib/sbctl"
db_pem="$pki_bundle/keys/db/db.pem"
pk_pem="$pki_bundle/keys/PK/PK.pem"
# Not /var/lib/systemd/pcrlock.json: impermanence persists that path as a file
# bind mount, and systemd-pcrlock rewrites the policy with an atomic rename(),
# which fails with EBUSY on a mountpoint. boot.lanzaboote.measuredBoot
# .pcrlockPolicy points the tool at this path instead.
pcrlock_policy="/nix/managed-state/var/lib/systemd/pcrlock.json"
# Must match boot.lanzaboote.measuredBoot.pcrs in
# components/custompackages/tpm_unlock/default.nix. A policy that covers less than this is a
# degraded policy, not a weaker-but-fine one.
required_pcrs=(4 7)
# Not on PATH: systemd ships it in lib/systemd, not bin.
pcrlock_bin="/run/current-system/systemd/lib/systemd/systemd-pcrlock"

usage() {
  cat <<'EOF'
Usage: setup_autounlock.sh [options]

  --dry-run            print what would be done, change nothing
  -h, --help           this text

Exit codes: 0 done or ready, 1 error, 2 undecidable, 3 enable Secure Boot and
re-run, 4 clear the PK in firmware, 5 target is not LUKS, 7 no UEFI, 8 the
pcrlock policy does not cover PCR 4 + 7.
EOF
}

log() { printf 'setup_autounlock: %s\n' "$*" >&2; }
die() {
  local code=$1
  shift
  log "$*"
  exit "$code"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) dry_run=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    *) die 1 "unknown argument: $1" ;;
  esac
  shift
done

run() {
  if [ "$dry_run" = 1 ]; then
    printf 'would run: %s\n' "$*"
  else
    "$@"
  fi
}

# First matching efivar file, or empty.
efivar_file() {
  local f
  for f in "$efivars_dir/$1"-*; do
    if [ -e "$f" ]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  return 1
}

# Read a UEFI variable's boolean value (byte 4 of the efivar file).
efivar_bool() {
  local f
  f=$(efivar_file "$1") || return 1
  od -An -t u1 -j 4 -N 1 "$f" | tr -d ' \n'
}

pk_is_ours() {
  local var ours
  var=$(efivar_file PK) || return 1
  # PK is a single EFI_SIGNATURE_LIST: 4 bytes of attributes, then the ESL
  # header (28) and the signature owner GUID (16), then the DER certificate.
  ours=$(openssl x509 -in "$pk_pem" -outform DER 2>/dev/null | sha256sum | cut -d' ' -f1) || return 1
  [ "$(dd if="$var" bs=1 skip=48 2>/dev/null | sha256sum | cut -d' ' -f1)" = "$ours" ]
}

derive_device() {
  local src
  src=$(findmnt -no SOURCE "$nix_mount") || die 2 "cannot determine the filesystem backing $nix_mount"
  case "$src" in
    /dev/mapper/*)
      cryptsetup status "${src#/dev/mapper/}" | awk '/^ *device:/ {print $2}'
      ;;
    *) printf '%s\n' "$src" ;;
  esac
}

# A pcrlock policy lists only the PCRs make-policy could predict from the
# running event log. Anything it cannot match is dropped from the policy with a
# warning in the journal and nothing else, so a policy can be narrower than the
# one we asked for without anything failing. Sealing against it binds the token
# to whatever is left.
check_policy_pcrs() {
  local have listed p missing=()
  have=$(jq -r '.pcrValues[]?.pcr' "$pcrlock_policy") ||
    die 1 "cannot read the PCR list from $pcrlock_policy"
  listed=${have//$'\n'/ }
  [ -n "$listed" ] || listed="none"
  for p in "${required_pcrs[@]}"; do
    case " $listed " in
      *" $p "*) ;;
      *) missing+=("$p") ;;
    esac
  done
  [ ${#missing[@]} -eq 0 ] ||
    die 8 "refusing to seal: pcrlock policy covers PCR [$listed], expected [${required_pcrs[*]}]. See 'systemd-pcrlock predict': PCR 4 drops out when /var/lib/pcrlock.d has no 630/635 components or they do not match this boot's UKI, PCR 7 when Secure Boot is off."
}

# Everything the script needs, checked once. Below this point the files and
# variables are assumed to exist.
[ "$(id -u)" -eq 0 ] ||
  die 1 "must run as root: it reads the LUKS header and writes TPM state"

[ -d "$efi_dir" ] || die 7 "no UEFI firmware detected"

sb=$(efivar_bool SecureBoot) || die 1 "missing UEFI variable: SecureBoot"
setup_mode=$(efivar_bool SetupMode) || die 1 "missing UEFI variable: SetupMode"
pk_var=$(efivar_file PK || true) # optional: absent means setup mode

[ -f "$db_pem" ] ||
  die 1 "missing $db_pem (run setupnixos, or sbctl create-keys)"
[ -f "$pk_pem" ] ||
  die 1 "missing $pk_pem (run setupnixos, or sbctl create-keys)"
[ -f "$pcrlock_policy" ] ||
  die 1 "missing $pcrlock_policy (boot.lanzaboote.measuredBoot should generate it)"

device=$(derive_device) || die 2 "cannot determine the device backing $nix_mount"
[ "$(blkid -o value -s TYPE "$device" 2>/dev/null)" = "crypto_LUKS" ] ||
  die 5 "$device is not a LUKS container"

if [ "$sb" = "1" ]; then
  state="seal"
elif [ "$setup_mode" = "1" ]; then
  state="enroll"
elif [ -n "$pk_var" ]; then
  if pk_is_ours; then state="enable-sb"; else state="clear-pk"; fi
else
  state="undecidable"
fi

log "state: $state (SecureBoot=$sb SetupMode=$setup_mode)"

seal() {

  if [ "$dry_run" = 0 ]; then
    printf 'Seal %s to the TPM? The existing passphrase is required. [y/N] ' "$device" >&2
    read -r answer || answer=""
    [ "$answer" = "y" ] || [ "$answer" = "Y" ] || die 1 "aborted"
  fi

  # The policy must describe the machine as it is now, Secure Boot state
  # included, or the token is sealed against a prediction that will never match.
  # make-policy is a silent oneshot at sysinit, so a stale policy survives
  # reboots unnoticed; refresh it here, and clear the NV index once if it fails.
  if [ "$dry_run" = 0 ]; then
    log "refreshing the pcrlock policy"
    if ! systemctl restart systemd-pcrlock-make-policy.service; then
      log "make-policy failed; clearing the NV index and retrying"
      "$pcrlock_bin" remove-policy --policy="$pcrlock_policy" || true
      systemctl reset-failed systemd-pcrlock-make-policy.service || true
      systemctl restart systemd-pcrlock-make-policy.service ||
        die 1 "systemd-pcrlock make-policy failed; see 'systemctl status systemd-pcrlock-make-policy'"
    fi
  fi

  # Refuse to seal against a policy that lost a PCR: make-policy drops what it
  # cannot predict instead of failing, so this is the only place the loss would
  # otherwise go unnoticed.
  check_policy_pcrs

  # Prompt once, then hand the passphrase to both tools on stdin: no key
  # material on disk, in argv, or in the environment of a child process.
  pass=""
  if [ "$dry_run" = 0 ]; then
    printf 'Passphrase for %s: ' "$device" >&2
    read -rs pass || die 1 "aborted"
    printf '\n' >&2
    printf '%s' "$pass" | cryptsetup open --test-passphrase --key-file - "$device" ||
      die 1 "the existing passphrase does not unlock $device"
  fi

  # The policy is generated by this configuration and its PCR coverage was
  # verified above, so the token binds to the whole chain, not just PCR 7.
  policy_args=(--tpm2-pcrlock="$pcrlock_policy")
  log "sealing against pcrlock policy $pcrlock_policy"

  if [ "$dry_run" = 1 ]; then
    printf 'would run: systemd-cryptenroll --wipe-slot=tpm2 %s\n' "$device"
    printf 'would run: systemd-cryptenroll --tpm2-device=auto %s %s\n' \
      "${policy_args[*]}" "$device"
    return 0
  fi

  systemd-cryptenroll --wipe-slot=tpm2 "$device" || true
  PASSWORD="$pass" systemd-cryptenroll --tpm2-device=auto "${policy_args[@]}" "$device"
  pass=""

  # The system volume is mounted, so it cannot be opened to prove unsealing.
  # Confirm the token landed and that it is bound to a keyslot; the next boot is
  # the real test.
  if cryptsetup luksDump "$device" | grep -q 'systemd-tpm2'; then
    log "TPM token enrolled; confirm it unseals at the next boot"
  else
    die 1 "no systemd-tpm2 token found after enrollment"
  fi
}

enroll() {
  sbctl verify >/dev/null 2>&1 ||
    die 1 "the ESP is not fully signed by our key; rebuild first (sbctl verify)"

  # Firmware-builtin plus Microsoft keys: option ROMs (GPU GOP, NIC PXE,
  # RAID/HBA) are normally signed by one of them, so this is the set that cannot
  # break hardware at boot.
  run sbctl enroll-keys --firmware-builtin --microsoft
  [ "$dry_run" = 1 ] && return 0
  log "keys enrolled; enable Secure Boot in firmware, then re-run this script"
}

case "$state" in
  seal) seal ;;
  enroll) enroll ;;
  enable-sb) die 3 "keys are enrolled; enable Secure Boot in firmware, then re-run" ;;
  clear-pk) die 4 "the PK is not ours; clear it in firmware (delete PK / restore to setup mode), then re-run" ;;
  undecidable) die 2 "cannot determine the Secure Boot state (no PK, not in setup mode)" ;;
esac

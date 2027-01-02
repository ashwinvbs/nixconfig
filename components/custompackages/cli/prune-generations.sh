#!/usr/bin/env bash
set -euo pipefail

# Prune the profile down to n generations (default 3), always keeping the
# generation the machine booted from and the one it is running.
#
# lanzaboote keeps one UKI per generation and systemd-pcrlock refuses more than
# four, so a profile that already holds four generations forces lzbt to drop one.
# The only generation it must never drop is the booted one — its UKI is what the
# TPM policy is built from, and without its prediction pcrlock removes PCR 4 from
# the policy and lzbt fails the install. Its callers — `nixos-update` and the
# upgrade unit's `preStart` — rely on the default of 3, so the upgrade's own
# generation makes the fourth.
#
# Generations are pruned *only* here. The periodic GC collects store paths and
# must not delete links: an age-based prune deleted the booted generation's link
# on nuc, which silently disabled the protection above and wedged the upgrades.

profile=/nix/var/nix/profiles/system
booted=/run/booted-system
current=/run/current-system
n=3
n_set=0

usage() {
  cat <<'EOF'
Usage: prune-generations [options] [n]

Prune the profile to n generations (default 3), always keeping the booted and
the current generation; a target below that pair is raised to it.

  --profile DIR   profile to prune (default /nix/var/nix/profiles/system)
  --booted PATH   the booted system (default /run/booted-system)
  --current PATH  the active system (default /run/current-system)
  -h, --help      show this help

The path options exist for the harness in components/test/test-prune-generations.nix.
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
  --profile)
    profile=${2:?--profile needs a directory}
    shift 2
    ;;
  --booted)
    booted=${2:?--booted needs a path}
    shift 2
    ;;
  --current)
    current=${2:?--current needs a path}
    shift 2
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
    echo "prune-generations: unknown option: $1" >&2
    usage >&2
    exit 2
    ;;
  *)
    if [ "$n_set" -eq 1 ]; then
      echo "prune-generations: only one n may be given" >&2
      exit 2
    fi
    n=$1
    n_set=1
    shift
    ;;
  esac
done
if [ "$#" -gt 0 ]; then
  echo "prune-generations: unexpected argument: $1" >&2
  exit 2
fi

case $n in
'' | *[!0-9]*)
  echo "prune-generations: n must be a positive integer, got '$n'" >&2
  exit 2
  ;;
esac
if [ "$n" -lt 1 ]; then
  echo "prune-generations: n must be at least 1, got $n" >&2
  exit 2
fi

booted_target=$(readlink -f "$booted")
current_target=$(readlink -f "$current")

generations=()
booted_gen=""
current_gen=""

for link in "$profile"-*-link; do
  [ -L "$link" ] || continue
  g=${link##*/system-}
  g=${g%-link}
  case $g in
  '' | *[!0-9]*) continue ;;
  esac
  generations+=("$g")
  target=$(readlink -f "$link")
  if [ "$target" = "$booted_target" ]; then
    booted_gen=$g
  fi
  if [ "$target" = "$current_target" ]; then
    current_gen=$g
  fi
done

if [ -z "$booted_gen" ]; then
  # Which generation is booted cannot be told from the links, so pruning could
  # delete the one generation that must stay. Leave the profile alone; a reboot
  # re-creates the link.
  echo "prune-generations: no generation link resolves to $booted_target" >&2
  echo "prune-generations: not pruning" >&2
  exit 0
fi

# The booted and current generations are the floor: a target below it cannot be
# honoured, so keep them both and say so rather than failing — the upgrade that
# calls this must not be blocked by an unreachable target.
floor=1
if [ -n "$current_gen" ] && [ "$current_gen" != "$booted_gen" ]; then
  floor=2
fi
if [ "$n" -lt "$floor" ]; then
  echo "prune-generations: keeping $floor generations; the booted and current ones differ and neither may go" >&2
  n=$floor
fi

if [ "${#generations[@]}" -le "$n" ]; then
  exit 0
fi

mapfile -t sorted < <(printf '%s\n' "${generations[@]}" | sort -n)

deletable=()
for g in "${sorted[@]}"; do
  if [ "$g" = "$booted_gen" ] || [ "$g" = "$current_gen" ]; then
    continue
  fi
  deletable+=("$g")
done

# Oldest first: the newest generations are the ones worth keeping for recovery.
excess=$((${#generations[@]} - n))
if [ "$excess" -gt "${#deletable[@]}" ]; then
  excess=${#deletable[@]}
fi
if [ "$excess" -le 0 ]; then
  exit 0
fi

echo "prune-generations: deleting generation(s) ${deletable[*]:0:$excess}; keeping booted $booted_gen, current ${current_gen:-none}, n=$n" >&2
nix-env --profile "$profile" --delete-generations "${deletable[@]:0:$excess}"

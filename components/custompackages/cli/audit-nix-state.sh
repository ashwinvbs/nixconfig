#!/usr/bin/env bash
#
# audit-nix-state - find stale data under the impermanence state root.
#
# Convention: <state_root>/X is persisted to X, either as a bind mount
# (/nix/state/home/ashwin/.ssh -> /home/ashwin/.ssh) or as a symlink.
#
# An entry is LIVE when its counterpart in the running system resolves to the
# same inode. Everything else is stale: data left behind by a persistence rule
# that no longer exists - a removed fileSystems entry, a disabled service, a
# renamed path. /nix/state is never wiped, so this accumulates forever.
#
# Paths in EXEMPT are known leftovers that are deliberately unmanaged; they are
# never reported and never cause a failure.
#
# Caveat: a bind mount that failed this boot is indistinguishable from stale
# data here. Check `systemctl --failed` before deleting anything.
#
# Live subtrees are pruned, and a directory is only reported when nothing
# beneath it is live, so the output is the frontier of the stale data rather
# than a dump of every file inside it.
#
# Usage: audit-nix-state [--all] [--root DIR] [--sys-root DIR]
#   -a, --all      list every stale path, not just each stale subtree root
#   -r, --root     state root to inspect (default: /nix/state)
#   -s, --sys-root prefix for the live-system side (default: /); useful for
#                  testing or inspecting an offline/rescue mount
#   -h, --help     show this help
#
# Exit: 0 = no stale data, 1 = stale data found, 2 = usage error.

set -uo pipefail

STATE_ROOT=${STATE_ROOT:-/nix/state}
SYS_ROOT=${SYS_ROOT:-}
list_all=false

usage() {
    sed -n '/^# Usage:/,/^# Exit:/p' "$0" | sed 's/^# \{0,1\}//'
}

while (( $# > 0 )); do
    case $1 in
        -a|--all)  list_all=true; shift ;;
        -r|--root) STATE_ROOT=${2:?--root needs a directory}; shift 2 ;;
        -s|--sys-root) SYS_ROOT=${2:?--sys-root needs a directory}; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) printf 'unknown argument: %s\n' "$1" >&2; usage >&2; exit 2 ;;
    esac
done

STATE_ROOT=${STATE_ROOT%/}
SYS_ROOT=${SYS_ROOT%/}

if [[ ! -d $STATE_ROOT ]]; then
    printf 'state root does not exist: %s\n' "$STATE_ROOT" >&2
    exit 2
fi

shopt -s nullglob dotglob

n_live=0
n_stale=0
n_unknown=0
n_exempt=0
STALE=()
SUBSTALE=()
LST=()

# State-root-relative paths that are intentionally unmanaged. Data here is not
# stale, it is just kept around for historic reasons.
EXEMPT=(
    /var/lib/tailscale   # predates tailscale being handled outside impermanence
)

# is_exempt RELATIVE_PATH - 0 if RELATIVE_PATH is exempt or inside an exemption.
is_exempt() {
    local rel=$1 entry
    for entry in "${EXEMPT[@]}"; do
        [[ $rel == "$entry" || $rel == "$entry/"* ]] && return 0
    done
    return 1
}

# is_live PATH
#   0 = persisted and reachable (bind mount or symlink to the same inode)
#   1 = stale
#   2 = cannot tell (permission denied on the state side)
is_live() {
    local path=$1 target state_id sys_id
    target=$SYS_ROOT${path#"$STATE_ROOT"}
    [[ -n $target ]] || return 1

    # -L so that a symlinked counterpart is resolved, not compared as a link.
    state_id=$(stat -L -c '%d:%i' -- "$path" 2>/dev/null) || return 2
    sys_id=$(stat -L -c '%d:%i' -- "$target" 2>/dev/null) || return 1
    [[ $state_id == "$sys_id" ]]
}

# list_subtree PATH - append PATH and every non-live path beneath it to LST.
list_subtree() {
    local path=$1 child rc
    LST+=("$path")
    [[ -d $path && -r $path && -x $path ]] || return 0
    for child in "$path"/*; do
        is_live "$child"
        rc=$?
        (( rc == 0 )) && continue
        (( rc == 2 )) && continue
        list_subtree "$child"
    done
}

# scan DIR - walk DIR, collecting stale entries into SUBSTALE.
# Returns 0 if DIR's subtree contains at least one live entry, 1 if the whole
# subtree is stale, 2 if it could not be inspected.
scan() {
    local dir=$1 child rc
    local -a found=()
    local subtree_live=false

    if [[ ! -r $dir || ! -x $dir ]]; then
        printf '[WARN]  cannot read %s (permission denied)\n' "$dir" >&2
        ((n_unknown++))
        SUBSTALE=()
        return 2
    fi

    for child in "$dir"/*; do
        if is_exempt "${child#"$STATE_ROOT"}"; then
            # Deliberately unmanaged: not stale, and it must not make its
            # ancestors look stale either.
            ((n_exempt++))
            subtree_live=true
            continue
        fi

        is_live "$child"
        rc=$?
        if (( rc == 0 )); then
            subtree_live=true
            ((n_live++))
            continue
        fi
        if (( rc == 2 )); then
            # Uninspectable: treat as live so no parent looks safe to delete.
            printf '[WARN]  cannot inspect %s (permission denied)\n' "$child" >&2
            ((n_unknown++))
            subtree_live=true
            continue
        fi

        if [[ -d $child ]]; then
            scan "$child"
            rc=$?
            if (( rc == 0 )); then
                # Partly live: report only the stale branches found inside it.
                subtree_live=true
                found+=("${SUBSTALE[@]}")
                continue
            elif (( rc == 2 )); then
                subtree_live=true
                continue
            fi
        fi

        # Fully stale: report the topmost entry, or everything with --all.
        if [[ $list_all == true ]]; then
            LST=()
            list_subtree "$child"
            found+=("${LST[@]}")
        else
            found+=("$child")
        fi
    done

    SUBSTALE=("${found[@]}")
    [[ $subtree_live == true ]]
}

if (( EUID != 0 )); then
    printf '[WARN]  not running as root; unreadable state is reported as unknown.\n' >&2
fi

echo "Scanning $STATE_ROOT for stale persisted data..."
echo "--------------------------------------------------"

scan "$STATE_ROOT"
STALE=(${SUBSTALE[@]+"${SUBSTALE[@]}"})
n_stale=${#STALE[@]}

for path in ${STALE[@]+"${STALE[@]}"}; do
    printf 'stale  %s\n' "$path"
done

echo "--------------------------------------------------"
if (( n_stale > 0 )); then
    printf '❌ %d stale entr%s found (%d live).\n' \
        "$n_stale" "$([[ $n_stale -eq 1 ]] && echo y || echo ies)" "$n_live"
    (( n_unknown > 0 )) && printf '   %d path(s) could not be inspected.\n' "$n_unknown"
    (( n_exempt > 0 )) && printf '   %d known-exempt path(s) ignored.\n' "$n_exempt"
    printf '   Reclaim with: rm -rf <path>   (after confirming no mount failed)\n'
    exit 1
fi

printf '✨ No stale data: all %d persisted path(s) are live.\n' "$n_live"
(( n_unknown > 0 )) && printf '   %d path(s) could not be inspected.\n' "$n_unknown"
(( n_exempt > 0 )) && printf '   %d known-exempt path(s) ignored.\n' "$n_exempt"
exit 0

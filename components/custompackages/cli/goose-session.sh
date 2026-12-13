#!/usr/bin/env bash
#
# One goose session per directory.
#
# The session name is derived from the physical path of the working directory
# (symlinks resolved, so a directory reached by two paths still maps to one
# session): <directory name>-<first 12 hex chars of sha256(path)>. A session
# with that name is resumed if it already exists (with its previous messages
# shown), otherwise it is created with that name.

if ! command -v goose >/dev/null 2>&1; then
  echo "goose-session: goose is not on PATH" >&2
  exit 1
fi

dir=$(pwd -P)
base=$(basename -- "$dir")
name="$base-$(printf '%s' "$dir" | sha256sum | cut -c1-12)"

sessions=$(goose session list --format json)
exists=$(jq -r --arg name "$name" 'any(.[]; .name == $name)' <<<"$sessions")

if [[ $exists == "true" ]]; then
  exec goose session --resume --name "$name" --history
fi

exec goose session --name "$name"

#!/usr/bin/env bash
#
# code-server login banner.
#
# Printed from environment.interactiveShellInit (see default.nix beside this
# file), i.e. at shell startup rather than when the service starts: the tailnet
# name only exists at runtime, so anything baked into the unit would be stale
# after a rename or a VPN that comes up late.
#
# Usage: code-server-banner [config.yaml]
#
# The environment is set by the module, which is only active when both
# services.code-server and services.tailscale are enabled:
#   CODE_SERVER_CONFIG    default for the config.yaml argument; it holds the
#                         password, so the banner cannot drift from it
#   CODE_SERVER_HOSTNAME  fallback host when the tailnet name is unknown
#   CODE_SERVER_PORT      code-server's port
#   CODE_SERVER_HTTPS     1 when nginx publishes code-server over the tailscale
#                         certificate
#
# `tailscale` is resolved from PATH rather than pinned to a store path:
# services.tailscale puts its package in environment.systemPackages, and
# leaving it out of runtimeInputs is what lets the harness stub it.

config_file="${1:-$CODE_SERVER_CONFIG}"

password="(unavailable; is code-server running?)"
if [ -f "$config_file" ]; then
  while IFS= read -r line; do
    case "$line" in
      "password: "*) password="${line#password: }" ;;
    esac
  done <"$config_file"
fi

url="http://$CODE_SERVER_HOSTNAME:$CODE_SERVER_PORT"

if [ "$CODE_SERVER_HTTPS" = "1" ]; then
  # One call, no state machine: if the node has a name in its status, that is
  # the tailnet FQDN. It carries a trailing dot (the DNS root). A missing name
  # (logged out, or a daemon that has not loaded a netmap yet) falls through to
  # the hostname above.
  fqdn=$(tailscale status --peers=false --json 2>/dev/null |
    jq -r '.Self.DNSName // empty' 2>/dev/null) || fqdn=""
  if [ -n "$fqdn" ]; then
    url="https://${fqdn%.}/"
  fi
fi

printf '\n\033[1;34m====================================================\033[0m\n'
printf '\033[1;32m🚀 code-server IDE is ready!\033[0m\n'
printf '\033[1;37mURL:      %s\033[0m\n' "$url"
printf '\033[1;37mPassword: %s\033[0m\n' "$password"
printf '\033[1;34m====================================================\033[0m\n\n'

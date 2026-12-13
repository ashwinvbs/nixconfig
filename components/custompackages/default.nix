{ ... }:

{
  # Software this repo provides, as opposed to `packageconfig/` which only
  # configures packages nixpkgs already ships. Each module here owns (or
  # extends) a `services.<name>`/`programs.<name>` namespace and is enabled by
  # a host setting that option, exactly like a third-party NixOS module would
  # be. See AGENTS.md, "The custom package convention".
  imports = [
    ./cli
    ./audio-sink.nix
    ./authproxy
    ./code-server-banner
    ./tailscale-cert.nix
    ./tpm-unlock
  ];
}

{
  config,
  lib,
  ...
}:

{
  # The TLS front-end that publishes this service over the tailscale
  # certificate lives with the certificate it consumes, in
  # components/custompackages/tailscale_cert.nix.
  config = lib.mkMerge [
    ({
      services.ollama = {
        user = "ollama";
        group = "ollama";
        # The default path is managed by service, so we cant bind mount into it.
        modelsDir = "/var/lib/ollama-models";
        environmentVariables = {
          OLLAMA_CONTEXT_LENGTH = "32768";
          OLLAMA_FLASH_ATTENTION = "1";
          OLLAMA_KV_CACHE_TYPE = "q4_0";
        };
      };
    })

    (lib.mkIf (config.services.ollama.enable && config.installconfig.impermanence.enable) {
      environment.persistence."/nix/state".directories = [
        {
          directory = config.services.ollama.modelsDir;
          user = config.services.ollama.user;
          group = config.services.ollama.group;
          mode = "0700";
        }
      ];
    })
  ];
}

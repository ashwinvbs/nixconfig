# authproxy: a local egress proxy that holds credentials for external HTTP APIs
# and injects them into outgoing requests, so local applications can call those
# APIs with no authentication configuration of their own.
#
#   curl http://openai.localhost/v1/models
#
# A client needs only `http://<name>.localhost`. nginx does the routing, TLS,
# connection pooling and streaming; the only bespoke logic is the njs module in
# ./auth.js, which reads a token file per request.
#
# Trust model: the boundary is loopback. Any local process can spend the
# credentials. Tokens live in files readable by the nginx worker user (group-
# readable), never by clients and never in the Nix store — `auth.token` is a
# string path for exactly that reason.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (lib)
    concatStringsSep
    hasPrefix
    mapAttrsToList
    mkEnableOption
    mkIf
    mkOption
    optionalString
    types
    ;

  cfg = config.services.authproxy;

  # Remote names become both a DNS label (`<name>.localhost`) and part of an
  # nginx `upstream` name, so the shape is asserted rather than assumed.
  validName = name: builtins.match "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?" name != null;

  hasControlChars = s: builtins.match ".*[[:cntrl:]].*" s != null;

  # HTTP field-name grammar (RFC 9110 token), minus the headers that would
  # change how the connection or the body is interpreted.
  connectionHeaders = [
    "host"
    "connection"
    "content-length"
    "transfer-encoding"
    "te"
    "trailer"
    "upgrade"
  ];
  validHeader =
    h:
    builtins.match "[!#$%&'*+.^_`|~0-9A-Za-z-]+" h != null
    && !(lib.elem (lib.toLower h) connectionHeaders)
    && !(hasPrefix "proxy-" (lib.toLower h));

  upstreamPort =
    r:
    if r.remote.port != null then
      r.remote.port
    else if r.remote.scheme == "https" then
      443
    else
      80;

  # Non-secret: remote name -> token path + auth scheme. World-readable.
  remotesJson = pkgs.writeText "authproxy-remotes.json" (
    builtins.toJSON (
      lib.mapAttrs (_: r: {
        token = r.auth.token;
        scheme = r.auth.scheme;
      }) cfg.remotes
    )
  );

  listenLoopback = [
    {
      addr = "127.0.0.1";
      port = cfg.port;
    }
    {
      addr = "[::1]";
      port = cfg.port;
    }
  ];

  remoteVhost =
    name: r:
    let
      isAuthorization = lib.toLower r.auth.header == "authorization";
      hasToken = r.auth.token != null;
    in
    {
      serverName = "${name}.localhost";
      listen = listenLoopback;

      # The njs module resolves the remote from this variable and writes the
      # header value into $auth_header, which `set` makes writable; the guard
      # runs in the access phase and answers 500 itself on any failure.
      extraConfig = ''
        set $auth_remote ${name};
        ${optionalString hasToken ''set $auth_header "";''}
        access_log /var/log/nginx/authproxy.log authproxy;
      '';

      locations."/" = {
        proxyPass = "${r.remote.scheme}://authproxy_${name}";

        extraConfig = ''
          ${optionalString hasToken "js_access auth.guard;"}

          proxy_http_version 1.1;
          proxy_set_header Connection "";

          proxy_set_header Host ${r.remote.hostname};

          # Client credentials never reach the upstream: Authorization is
          # cleared whenever it is not the header we inject, and the configured
          # header is replaced (or cleared when no token is configured).
          ${optionalString (!isAuthorization) ''proxy_set_header Authorization "";''}
          ${
            if hasToken then
              "proxy_set_header ${r.auth.header} $auth_header;"
            else
              ''proxy_set_header ${r.auth.header} "";''
          }

          # The upstream is not supposed to learn anything about the client.
          proxy_set_header Forwarded "";
          proxy_set_header X-Forwarded-For "";
          proxy_set_header X-Forwarded-Host "";
          proxy_set_header X-Forwarded-Proto "";

          ${optionalString (r.remote.scheme == "https") ''
            # TLS to the upstream: SNI, and verification against the platform
            # CA bundle.
            proxy_ssl_server_name on;
            proxy_ssl_name ${r.remote.hostname};
            proxy_ssl_verify on;
            proxy_ssl_trusted_certificate ${toString config.security.pki.caBundle};
          ''}

          # Transparency: method, path, query and body pass through unchanged,
          # and responses stream without buffering.
          client_max_body_size 0;
          proxy_request_buffering off;
          proxy_buffering off;
          proxy_connect_timeout 10s;
          proxy_read_timeout 300s;
          proxy_send_timeout 300s;
        '';
      };
    };
in
{
  options.services.authproxy = {
    enable = mkEnableOption "authproxy, a loopback egress proxy that injects API credentials";

    port = mkOption {
      type = types.port;
      default = 80;
      description = "Loopback port the proxy listens on, for every generated vhost.";
    };

    remotes = mkOption {
      default = { };
      description = ''
        Remotes keyed by name. A remote named `openai` is reachable at
        `http://openai.localhost` and forwards to its configured upstream.
      '';
      type = types.attrsOf (
        types.submodule (
          { name, ... }:
          {
            options = {
              remote = {
                scheme = mkOption {
                  type = types.enum [
                    "http"
                    "https"
                  ];
                  default = "https";
                  description = "Upstream scheme.";
                };

                hostname = mkOption {
                  type = types.str;
                  default = "${name}.com";
                  description = "Upstream host (DNS name or IP), used for `Host` and SNI.";
                };

                port = mkOption {
                  type = types.nullOr types.port;
                  default = null;
                  description = "Upstream port; derived from `scheme` when null.";
                };
              };

              auth = {
                token = mkOption {
                  type = types.nullOr types.str;
                  default = null;
                  description = ''
                    Absolute path to the token file, or null for a remote that
                    needs no credential. A string path, never `types.path`: a
                    path literal is copied into the world-readable store.
                    The file must be readable by the nginx worker user (group
                    `nginx`, mode 0640).
                  '';
                };

                header = mkOption {
                  type = types.str;
                  default = "authorization";
                  description = "Header to inject, and to strip from client requests.";
                };

                scheme = mkOption {
                  type = types.str;
                  default = "Bearer ";
                  description = "Value prefix for the token; empty means the raw token.";
                };
              };
            };
          }
        )
      );
    };
  };

  config = mkIf cfg.enable {
    assertions =
      mapAttrsToList (name: _: {
        assertion = validName name;
        message = "services.authproxy.remotes.${name}: not a DNS label (^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$)";
      }) cfg.remotes
      ++ mapAttrsToList (name: r: {
        assertion = r.auth.token == null || (hasPrefix "/" r.auth.token && !hasControlChars r.auth.token);
        message = "services.authproxy.remotes.${name}.auth.token: must be null or an absolute path string without control characters";
      }) cfg.remotes
      ++ mapAttrsToList (name: r: {
        assertion = validHeader r.auth.header;
        message = "services.authproxy.remotes.${name}.auth.header: '${r.auth.header}' is not a valid HTTP field name, or is connection-level";
      }) cfg.remotes
      ++ mapAttrsToList (name: r: {
        assertion = !hasControlChars r.auth.scheme;
        message = "services.authproxy.remotes.${name}.auth.scheme: must not contain control characters";
      }) cfg.remotes;

    services.nginx = {
      enable = true;

      # `js_import` needs an nginx built with the njs module. mkDefault, so a
      # host that already picked an nginx package keeps it.
      package = lib.mkDefault (pkgs.nginx.override { modules = [ pkgs.nginxModules.njs ]; });

      # Directives that must precede the generated server blocks: nginx resolves
      # log_format at parse time, and the vhosts reference $auth_header and the
      # upstreams. `appendHttpConfig` is emitted *after* the vhosts, so this has
      # to go in commonHttpConfig.
      commonHttpConfig = ''
        js_import auth from ${./auth.js};

        # $uri excludes the query string; headers and bodies are never logged.
        log_format authproxy '$remote_addr $host "$request_method $uri" '
                             '$status $request_time $bytes_sent $upstream_status';

        ${concatStringsSep "\n" (
          mapAttrsToList (name: r: ''
            upstream authproxy_${name} {
              server ${r.remote.hostname}:${toString (upstreamPort r)};
              keepalive 32;
            }
          '') cfg.remotes
        )}
      '';

      virtualHosts = {
        # Unknown hosts are rejected rather than forwarded. A pre-existing
        # default_server on the same address/port is a conflict (nginx -t
        # fails), which is intended: this module owns the loopback port.
        "authproxy-default" = {
          default = true;
          serverName = "_";
          listen = listenLoopback;
          locations."/".return = "421";
          extraConfig = ''
            access_log /var/log/nginx/authproxy.log authproxy;
          '';
        };
      }
      // lib.mapAttrs' (name: r: lib.nameValuePair "${name}.localhost" (remoteVhost name r)) cfg.remotes;
    };

    environment.etc."nginx/authproxy/remotes.json".source = remotesJson;

    networking.hosts."127.0.0.1" = map (name: "${name}.localhost") (lib.attrNames cfg.remotes);
  };
}

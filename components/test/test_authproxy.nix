# Exercises components/custompackages/authproxy: a TLS mock upstream behind the
# proxy, asserting the contract the design doc specifies — credential injection,
# Host rewrite, path/query preservation, client credential stripping, 421 for
# unknown hosts, 500 (upstream never contacted) for a token that cannot be read
# or is malformed, 502 for an unreachable upstream, 3xx pass-through, chunked
# streaming, and an access log that never contains the query string or a token.
#
# The upstream leg is https-only, so the mock serves TLS with a certificate from
# a throwaway CA that the node trusts via security.pki.certificateFiles. That
# also pins proxy_ssl_verify: a mock with an untrusted certificate would fail
# the handshake instead of quietly working.
#
# To execute: nix-build ./components/test/test_authproxy.nix
let
  nixpkgs = fetchTarball "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";
  pkgs = import nixpkgs {
    config.allowUnfree = true;
    overlays = [ ];
  };

  testCerts = pkgs.runCommand "authproxy-test-certs" { nativeBuildInputs = [ pkgs.openssl ]; } ''
    mkdir -p $out
    openssl req -x509 -newkey rsa:2048 -nodes -days 2 \
      -keyout $out/ca.key -out $out/ca.crt -subj "/CN=authproxy-test-ca" \
      -addext "basicConstraints=critical,CA:TRUE" \
      -addext "keyUsage=critical,keyCertSign,cRLSign"
    openssl req -newkey rsa:2048 -nodes \
      -keyout $out/server.key -out $out/server.csr -subj "/CN=127.0.0.1"
    printf "subjectAltName=DNS:upstream.test,IP:127.0.0.1\n" > $out/san.cnf
    openssl x509 -req -in $out/server.csr -CA $out/ca.crt -CAkey $out/ca.key \
      -CAcreateserial -out $out/server.crt -days 2 -extfile $out/san.cnf
  '';

  # Echoes back the headers it received, and serves a redirect and a chunked
  # response. Appends every request path to /tmp/mock-hits so the test can
  # prove the upstream was never contacted on the failure paths.
  mockUpstream = pkgs.writeText "mock-upstream.py" ''
    import http.server, json, ssl

    HITS = "/tmp/mock-hits"
    CERT = "${testCerts}/server.crt"
    KEY = "${testCerts}/server.key"

    class Handler(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def do_GET(self):
            with open(HITS, "a") as f:
                f.write(self.path + "\n")

            if self.path.startswith("/redirect"):
                self.send_response(302)
                self.send_header("Location", "https://example.invalid/elsewhere")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return

            if self.path.startswith("/chunked"):
                self.send_response(200)
                self.send_header("Content-Type", "text/plain")
                self.send_header("Transfer-Encoding", "chunked")
                self.end_headers()
                for part in (b"alpha", b"beta"):
                    self.wfile.write(b"%x\r\n" % len(part) + part + b"\r\n")
                self.wfile.write(b"0\r\n\r\n")
                return

            body = json.dumps({
                "path": self.path,
                "host": self.headers.get("Host"),
                "authorization": self.headers.get("Authorization"),
                "custom": self.headers.get("X-Api-Key"),
                "forwarded": self.headers.get("Forwarded"),
                "xff": self.headers.get("X-Forwarded-For"),
            }).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(CERT, KEY)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
    server.socket = ctx.wrap_socket(server.socket, server_side=True)
    server.serve_forever()
  '';
in
pkgs.testers.runNixOSTest {
  name = "authproxy";

  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ ../custompackages/authproxy ];

      services.authproxy = {
        enable = true;
        remotes = {
          # Bearer token, default header.
          mock = {
            remote = {
              hostname = "upstream.test";
              port = 8443;
            };
            auth.token = "/run/secrets/mock-token";
          };

          # Raw token in a non-Authorization header.
          custom = {
            remote = {
              hostname = "upstream.test";
              port = 8443;
            };
            auth = {
              token = "/run/secrets/mock-token";
              header = "x-api-key";
              scheme = "";
            };
          };

          # No credential: the configured header must be cleared, not forwarded.
          notoken.remote = {
            hostname = "upstream.test";
            port = 8443;
          };

          # Token file that does not exist.
          missing = {
            remote = {
              hostname = "upstream.test";
              port = 8443;
            };
            auth.token = "/run/secrets/does-not-exist";
          };

          # Token file containing an interior newline.
          badtoken = {
            remote = {
              hostname = "upstream.test";
              port = 8443;
            };
            auth.token = "/run/secrets/bad-token";
          };

          # Nothing listening on the port.
          down = {
            remote = {
              hostname = "127.0.0.1";
              port = 8081;
            };
            auth.token = "/run/secrets/mock-token";
          };
        };
      };

      # The mock answers to a DNS name: proxy_ssl_verify checks the certificate
      # against remote.hostname, which is what real remotes use.
      networking.hosts."127.0.0.1" = [ "upstream.test" ];

      # Trust the throwaway CA, so proxy_ssl_verify succeeds against the mock.
      security.pki.certificateFiles = [ "${testCerts}/ca.crt" ];

      systemd.services.mock-upstream = {
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = "${pkgs.python3}/bin/python3 ${mockUpstream}";
          Restart = "always";
        };
      };

      environment.systemPackages = [ pkgs.curl ];
    };

  testScript = ''
    import json

    machine.wait_for_unit("nginx.service")
    machine.wait_for_unit("mock-upstream.service")
    machine.wait_for_open_port(80)
    machine.wait_for_open_port(8443)

    # Token files: group-readable by the nginx worker, never world-readable.
    machine.succeed("install -d -m 0750 -o root -g nginx /run/secrets")
    machine.succeed("printf %s hunter2 > /run/secrets/mock-token")
    machine.succeed("printf 'abc\\ndef' > /run/secrets/bad-token")
    machine.succeed("chown root:nginx /run/secrets/mock-token /run/secrets/bad-token")
    machine.succeed("chmod 0640 /run/secrets/mock-token /run/secrets/bad-token")

    def status(url, *headers):
        hdrs = " ".join("-H '%s'" % h for h in headers)
        return int(machine.succeed("curl -s -o /dev/null -w '%%{http_code}' %s '%s'" % (hdrs, url)))

    def body(url, *headers):
        hdrs = " ".join("-H '%s'" % h for h in headers)
        return machine.succeed("curl -sS %s '%s'" % (hdrs, url))

    # The hosts entry is written, and resolves.
    machine.succeed("grep -q 'mock.localhost' /etc/hosts")
    machine.succeed("getent hosts mock.localhost")

    # Injection, Host rewrite, path+query preservation, client credential and
    # forwarding-header stripping.
    r = json.loads(body("http://mock.localhost/echo?a=1&b=2", "Authorization: Bearer CLIENT"))
    assert r["authorization"] == "Bearer hunter2", r
    assert r["host"] == "upstream.test", r
    assert r["path"] == "/echo?a=1&b=2", r
    assert r["forwarded"] is None, r
    assert r["xff"] is None, r

    # A non-Authorization header: raw token injected, client Authorization gone.
    r = json.loads(body("http://custom.localhost/echo", "Authorization: Bearer CLIENT", "X-Api-Key: client"))
    assert r["custom"] == "hunter2", r
    assert r["authorization"] is None, r

    # No token configured: the header is cleared, the request still succeeds.
    r = json.loads(body("http://notoken.localhost/echo", "Authorization: Bearer CLIENT"))
    assert r["authorization"] is None, r

    # Unknown host -> 421.
    s = status("http://127.0.0.1/", "Host: nope.localhost")
    assert s == 421, s

    # Failure paths: 500, and the upstream is never contacted.
    hits = int(machine.succeed("wc -l < /tmp/mock-hits"))
    s = status("http://missing.localhost/echo")
    assert s == 500, s
    s = status("http://badtoken.localhost/echo")
    assert s == 500, s
    assert int(machine.succeed("wc -l < /tmp/mock-hits")) == hits
    machine.wait_until_succeeds("journalctl -u nginx | grep -q 'authproxy: cannot read token'")
    machine.succeed("journalctl -u nginx | grep -q 'authproxy: invalid token'")

    # Upstream unreachable -> 502.
    s = status("http://down.localhost/echo")
    assert s == 502, s

    # 3xx passes through with its Location intact.
    s = status("http://mock.localhost/redirect")
    assert s == 302, s
    machine.succeed("curl -s -o /dev/null -D - http://mock.localhost/redirect | grep -qi 'location: https://example.invalid/elsewhere'")

    # Chunked response streams through.
    assert machine.succeed("curl -sS http://mock.localhost/chunked") == "alphabeta"

    # The access log has the path but neither the query string nor the token.
    machine.succeed("grep -q 'GET /echo\"' /var/log/nginx/authproxy.log")
    machine.fail("grep -q 'a=1' /var/log/nginx/authproxy.log")
    machine.fail("grep -q 'hunter2' /var/log/nginx/authproxy.log")
    machine.succeed("grep -q ' 421 ' /var/log/nginx/authproxy.log")
  '';
}

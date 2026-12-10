// authproxy njs module.
//
// nginx has no inline form for these hooks: `js_import` takes a file path, so
// the logic lives here, while the per-remote data lives in the generated
// /etc/nginx/authproxy/remotes.json.
//
// Contract: `js_access auth.guard;` runs in the access phase, before the proxy
// handler. It reads `$auth_remote` (set per server block), resolves the remote,
// reads its token file, and writes the full header value into `$auth_header`
// (a writable variable declared with `set` in the same server block).
//
// On any failure it logs with r.error() and finalizes the request with 500, so
// the upstream is never contacted. That explicit r.return() is load-bearing: an
// uncaught exception from a variable handler does not produce 500 — nginx logs
// it and carries on with an empty value, which would let the request through
// unauthenticated. Returning "" is equally wrong for the same reason.
//
// Reading the token on every request makes rotation immediate; the read is
// page-cached and costs microseconds.

import fs from 'fs';

const CONFIG = '/etc/nginx/authproxy/remotes.json';
let remotes = null;

// Lazy, so a missing remotes.json is reported per request rather than crashing
// worker initialization.
function load() {
  if (remotes === null) {
    remotes = JSON.parse(fs.readFileSync(CONFIG, 'utf8'));
  }
  return remotes;
}

function fail(r, name, reason) {
  r.error(`authproxy: ${reason} for "${name}"`);
}

// Returns the header value, or null after logging why it could not be built.
function value(r) {
  const name = r.variables.auth_remote;

  let remote;
  try {
    remote = load()[name];
  } catch (e) {
    fail(r, name, `cannot load ${CONFIG}: ${e.message}`);
    return null;
  }
  if (!remote) {
    fail(r, name, 'no such remote');
    return null;
  }

  let token;
  try {
    token = fs.readFileSync(remote.token, 'utf8').replace(/[\r\n]+$/, '');
  } catch (e) {
    fail(r, name, `cannot read token: ${e.message}`);
    return null;
  }
  if (token === '' || /[\r\n\0]/.test(token)) {
    fail(r, name, 'invalid token');
    return null;
  }

  return remote.scheme + token;
}

function guard(r) {
  const v = value(r);
  if (v === null) {
    r.return(500);
    return;
  }
  r.variables.auth_header = v;
}

export default { guard };

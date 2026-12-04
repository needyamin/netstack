# netstack — build plan

## Goal

One Spid3r package (`netstack`) that gives developers a single, Result-based API for
HTTP/HTTPS work: requests with headers, cookies, timeouts, redirects, retries,
multipart uploads/downloads and proxy routing, plus REST conveniences, a GraphQL
client, auth schemes (Basic / Bearer / API key / JWT HS256), URL utilities and
leveled logging. Consumers import only `netstack/lib`.

## Hard scope boundary (read this first)

`netstack` covers the **application protocols**: HTTP/HTTPS, REST shapes, GraphQL,
auth and URL handling. Raw transports belong to other packages:

- TCP / UDP / WebSocket — `nettransport` (separate package, separate owner)
- FTP / SFTP — separate package, separate owner

There is deliberately **no shell interpreter** anywhere in `netstack`. Everything
runs on Spid3r builtins (`http_fetch`, `multipart_*`, `base64_*`, `hmac_sha256`,
`sha256`, `json_*`, `env`, `exec_capture`) — `exec_capture` is used only to drive
`curl` directly (argv list, no shell) for the proxy path.

## Verified runtime facts (Spid3r 1.5.6, probed live)

These were confirmed by running probe programs against the installed toolchain;
every module below is built on them:

- `http_fetch(method, url, headers_map_or_null, body_string_or_bytes_or_null, opts)`
  — **method first**. Returns `Result<map>` with keys `status` (int),
  `headers` (map, **lower-cased keys**, multiple `set-cookie` values comma-joined),
  `body` (string) and `body_bytes` (bytes). Accepted opts: `follow_redirects`
  (bool) and `max_redirects` (int) only — there is **no** native timeout, proxy or
  TLS-insecurity option. GET/HEAD/PUT/DELETE/PATCH/POST all work; bytes bodies are
  accepted.
- `multipart_build(boundary, parts)` → `Result<bytes>`; each part is a map with
  `name` plus either `value` (text) or `filename` / `content_type` / `data`
  (string or bytes). `multipart_parse(body, content_type_header)` →
  `Result<map>` with `boundary` and `parts` (each with `data` bytes, `text`, `size`).
- `base64_encode` → string; `base64_decode` → bytes; `base64_url_encode` is
  **already unpadded and URL-safe** (exactly what JWT needs); `base64_url_decode`
  → bytes and accepts padded or unpadded input.
- `bytes.utf8()` decodes bytes to text in 1.5.6 (the LB-06 gap is fixed).
- `sha256(text)` and `hmac_sha256(key, data)` return lowercase hex strings —
  key comes **first** in `hmac_sha256` (verified against the known
  `HMAC-SHA256("key", "The quick brown fox…")` vector).
- `json_parse` throws on bad input (always wrapped in try/catch here);
  `json_write(value)` → string.
- `exec_capture(bin, argv, stdin_or_null)` → `Result<map{code, stdout, stderr}>`;
  the third argument is **stdin**, not options.
- `file_open(path, mode)` → Result fd; `file_write(fd, string_or_bytes)`;
  `file_read(fd, max_bytes)` → Result bytes; `file_read_line(fd)`;
  `file_close(fd)`; `file_size(path)`; `file_delete(path)`; modes `r`, `w`, `a`,
  `rb`, `wb` all work.
- `read_bytes(path)` / `write_bytes(path, bytes)` → Results.
- `spawn(fn)` → task handle with `.is_done()` / `.join()` (no cancel, no
  join-timeout) — timeouts are therefore best-effort poll loops.
- When `http_fetch` follows redirects internally, only the **final** response is
  returned — `Set-Cookie` headers on intermediate redirect hops are invisible.
  The cookie jar therefore only captures cookies the final response carries.
- `%{...}` and `{name}` inside string literals are interpolation — the curl
  `-w %{http_code}` format string is assembled via `chr()` codes.
- Top-level `let` state is mutable across calls (the logger relies on this);
  `chr(n)` exists for ANSI escapes.

## Capability matrix (v0.1.0)

| API | Engine | Notes |
| --- | --- | --- |
| `request`, `get`, `post`, `put`, `patch`, `delete`, `head`, `post_json`, `post_form`, `get_json` | `http_fetch` | method validation, normalized response map |
| redirects | `http_fetch` opts | `follow_redirects` / `max_redirects`, default on, 8 hops |
| timeouts | `spawn` + poll | best-effort; the underlying request cannot be cancelled, so on timeout the connection is abandoned |
| retries | package logic | attempt count + exponential backoff, retriable statuses default `429, 500, 502, 503, 504` |
| cookies | package logic | in-memory jar keyed by host; parses comma-joined `set-cookie`; sends `Cookie` header |
| multipart | `multipart_build` / `multipart_parse` | fields + file parts (from disk via `read_bytes`, or inline data) |
| download | `write_bytes` / `file_write` | binary via `body_bytes`, text variant writes `body` |
| upload | `multipart_build` + `http_fetch` | bytes body straight into the request |
| proxy | `exec_capture("curl", …)` | only when `proxy` opt set; curl resolved from PATH or `SPID3R_NETSTACK_CURL`; no shell |
| auth | `base64_*` + `hmac_sha256` | Basic, Bearer, arbitrary API-key header, JWT HS256 encode/decode/verify with exp/nbf/iat leeway |
| GraphQL | `http_fetch` + `json_*` | variables, operationName, bearer/headers, error surfacing per GraphQL convention |
| logging | package state | leveled (trace..silent), scoped, optional ANSI colors |

## Architecture

```
netstack/
├── spider.toml          # registry entry (no [bin] yet — CLI is a later phase)
├── PLAN.md
├── .gitattributes
├── src/
│   ├── lib.mt           # public facade: every public function re-exported flat
│   ├── core.mt          # result helpers, defensive field access, hex/JSON/bytes utils
│   ├── url.mt           # URL parse/build/join/normalize, percent-encoding, query maps
│   ├── logger.mt        # leveled, scoped logging with optional colors
│   ├── http.mt          # HTTP client: requests, retries, cookies, multipart,
│   │                    # upload/download, curl-backed proxy path
│   ├── auth.mt          # Basic/Bearer/API-key headers, JWT HS256, OAuth2 CC grant
│   └── graphql.mt       # GraphQL query/mutation client
└── tests/               # owned by the test teammate (task #5) — not created here
```

`nettransport` (task #3) and the FTP/SFTP owner (task #4) add their own modules;
`src/lib.mt` re-exports everything under collision-free prefixes (`tp_` for
TCP/UDP transport, `ws_` for WebSocket — native builtin names like `tcp_connect`
or `ws_send` are deliberately avoided so `spid3r check` stays warning-free), and
`ft_`/`sftp_` re-exports follow the same rule when file_transfer.mt lands.

### Transport facade names (exact, `import "netstack/lib" as ns;`)

TCP/UDP — `tp_` + transport.mt's own function names:

| Facade | Purpose |
| --- | --- |
| `tp_connect(host, port, opts)` / `tp_connect_addr(addr, opts)` | open TCP conn |
| `tp_listen(host, port, opts)` / `tp_listen_addr(addr, opts)` | TCP listener |
| `tp_accept(listener, opts)` / `tp_accept_timeout(listener, wait_ms, opts)` | accept |
| `tp_read(conn, max, opts)` / `tp_read_exact(conn, n, opts)` | read |
| `tp_read_line(conn, opts)` / `tp_read_until(conn, delim, opts)` | line/delim reads |
| `tp_write(conn, data, opts)` / `tp_write_bytes(conn, data, opts)` | write |
| `tp_set_timeout(conn, ms)` | per-conn timeout |
| `tp_local(handle)` / `tp_peer(conn)` / `tp_info(handle)` / `tp_is_open(handle)` | generic (TCP conns, listeners, UDP sockets) |
| `tp_poll(conns, opts)` / `tp_close(handle)` | generic |
| `tp_bind(host, port, opts)` / `tp_bind_addr(addr, opts)` | UDP socket |
| `tp_send(sock, addr, data, opts)` / `tp_send_parts(sock, host, port, data, opts)` | UDP send |
| `tp_recv(sock, max, opts)` / `tp_broadcast(sock, enable)` | UDP recv/broadcast |
| `format_addr`, `split_addr`, `is_valid_port`, `is_valid_bind_port`, `resolve_timeout`, `resolve_max`, `bytes_to_string` | shared utils (unprefixed) |

WebSocket — `ws_` prefix; `ws_send`, `ws_send_bytes`, `ws_recv` and `ws_close`
are native builtin names, so the facade uses these instead:

| Facade | Purpose |
| --- | --- |
| `ws_open(url, opts)` | open ws:// or wss:// |
| `ws_write(h, text, opts)` / `ws_write_bytes(h, data, opts)` | send text/binary frame |
| `ws_read(h, opts)` | next message `{type, data}` |
| `ws_recv_raw(h)` | runtime passthrough |
| `ws_text(h, opts)` / `ws_binary(h, opts)` | typed receive |
| `ws_disconnect(h)` / `ws_is_open(h)` / `ws_info(h)` | lifecycle |

FTP/FTPS/SFTP — `ft_` + file_transfer.mt's own function names (none collide
with builtins or existing facade names; every function returns Result):

| Facade | Purpose |
| --- | --- |
| `ft_default_opts()` | normalized opts map (port/user/password/private_key/known_hosts/insecure/ssl/active_mode/timeout_ms/engine/curl_path/sftp_path) |
| `ft_validate_host` / `ft_validate_port` / `ft_validate_user` / `ft_validate_password` / `ft_validate_remote_path` / `ft_validate_local_path` | input validation |
| `ft_parse_target(raw)` | parse ftp://ftps://sftp:// target (scheme, host, port, user, password, path) |
| `ft_resolve_curl(o)` / `ft_resolve_sftp(o)` | engine binary resolution (env overrides: `SPID3R_NETSTACK_CURL`, `SPID3R_NETSTACK_SFTP`) |
| `ft_capabilities()` / `ft_probe()` | usable engines + resolved tools/versions |
| `ft_upload(target, local_path, opts)` / `ft_download(target, local_path, opts)` | transfers |
| `ft_list_remote(target, opts)` / `ft_delete(target, opts)` / `ft_mkdir(target, opts)` | remote ops |

The prefix rule for future re-exports (e.g. `ft_`/`sftp_`): facade name =
prefix + module function name, and any facade name that matches a native
builtin is respelled — never a bare builtin name.

## API contract

Every network call returns a Spid3r `Result`:

- `ok(map(...))` — a payload map with stable keys (`status`, `headers`, `body`,
  `body_bytes`, `duration_ms`, …)
- `err("reason")` — validation failure, network failure, timeout, non-2xx for the
  strict helpers, or missing tool (curl for proxy)

Pure helpers (URL encoding, header builders, hashing) return plain values.
Naming is flat (`request`, `post_json`, `jwt_verify_hs256`, …) following the
`nettools` idiom; the README groups them as namespaces for readability.

## Phases

1. **v0.1.0 (this folder):** HTTP/HTTPS client, REST + GraphQL, auth, URL utils,
   logger. No publishing yet.
2. **v0.2.0:** cookie persistence, HTTP cache hints, SSE/streaming helper on top
   of `tcp_*` from `nettransport`, WebSocket client bridging to `nettransport`.
3. **v0.3.0:** `netstack` CLI (`nshttp`) for scripted requests, request-file
   format, export as cURL args.

## Verification

- `spid3r check` on every `src/*.mt` (run before handoff)
- live smoke: `get_json` against httpbin, redirect chase, retry on 503,
  cookie round-trip, multipart upload echo, download to disk, proxied request
  via curl, JWT encode→verify round trip, GraphQL query against a public endpoint
- `spid3r test` once the test teammate lands `tests/`

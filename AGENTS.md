# truss-echo-server

An HTTP/1.1 echo server written in [Truss](https://github.com/finiteloop/truss), split into a reusable
server library and the echo application. It is a small demonstration of the language, so prefer the
plain, readable form over a clever one.

Load the `truss` skill before reading, writing, or fixing Truss. The language, the proof techniques, the
diagnostics, and the toolchain's behavior are documented there, and a new surprise of that kind is
recorded there (`references/pitfalls.md`). This file holds only what is specific to this codebase.

Everything written in this repository is in English: the README, documentation, comments, log and test
messages, commit messages, and pull requests.

## Commands

```sh
make bootstrap   # build the pinned Truss toolchain into .toolchain/ (minutes; needs network)
make deps        # scripts/lock.sh: restore packages/ stores, refresh locks and package.proof
make check       # truss check + truss proof check (no build)
make test        # truss test for the library and the app
make e2e         # build, then scripts/e2e.sh (curl + nc against the real binary)
make verify      # fmt-check, check, test, e2e — run this before calling work done
make fmt
```

## Layout

- `lib/plainhttp/server/plain_http.truss` — the `PlainHttp` contract (package `plainhttp/server`).
- `lib/plainhttp/server/reactor/` — its provider (package `plainhttp/server/reactor`), over the standard
  `TcpReactor` and the HTTP/1 dispatch parser.
- `lib/plainhttp/server/tests/loopback/` — library integration test; a forked worker is the client.
- `apps/echo-server/` — the application: `routing.truss` and `config.truss` are pure, `main.truss` is the
  shell, `log.truss` writes JSON lines. Tests in `tests/` compile together with these sources (`with .`).
- `truss.workspace` maps the two library package IDs to their directories.

## When you change things

- After editing the contract or the provider, or any `package.truss`, run `make deps`.
- A new package has to be added to `scripts/lock.sh` to get its store and lock.
- The workspace size `PLAIN_HTTP_WORK_BYTES` (282784) is repeated as a literal in
  `apps/echo-server/main.truss` and in the loopback test. Change them together. The offsets of the
  shared state at the end of the workspace (`WALL_AT` … `TURN_AT`) are in the provider.

## Design decisions

- The `Server` representation holds only the reactor. Per-connection state, the time limits of the
  latest turn, the drain flag, and the fairness turn live in the caller's workspace bytes, which is why
  `respond`, `drain`, and `draining` take the workspace and no server. An earlier version kept the
  limits and flags in the representation (five fields); a sixth field made proof publication reject an
  unrelated function (`deliver`), so do not grow the representation again.
- There is no TLS. A TLS provider over the standard `TlsReactor` was built once and removed: it needs
  the Rustls engine, a native build (`truss-bootstrap build-native`, macOS arm64 only in practice), and
  provider proofs accepted by both compilers, which is more machinery than this demonstration is for.
  `make check` therefore uses `truss` only. `truss-bootstrap proof check` currently rejects the
  provider's `listen`, and that is not a defect to fix here.
- `log.truss` is split into small functions to stay inside the proof-search budget.

## Testing notes

- `scripts/e2e.sh` starts the server with `PORT=0` and reads the port from the `listening` log record.
- Background jobs of a non-interactive shell ignore SIGINT, so the script only sends SIGTERM.
- Use `curl --noproxy '*'` for loopback requests.

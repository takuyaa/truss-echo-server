# truss-echo-server

An HTTP/1.1 echo server written in [Truss](https://github.com/finiteloop/truss), split into a reusable
server library and the echo application. It is a small demonstration of the language, so prefer the
plain, readable form over a clever one.

Load the `truss` skill before reading, writing, or fixing Truss. The language, the proof techniques, the
diagnostics, and the toolchain's behavior are documented there, and a new surprise of that kind is
recorded there (`references/pitfalls.md`). This file holds only what is specific to this codebase.

The skill is written to work in any Truss project. Keep this repository's paths, commands, function
names, and decisions out of it, and put them here.

Everything written in this repository is in English: the README, documentation, comments, log and test
messages, commit messages, and pull requests.

## Toolchain

`make bootstrap` builds Truss at the commit pinned in `scripts/bootstrap-toolchain.sh` (`TRUSS_COMMIT`,
stamped into `.toolchain/truss.commit`). The skill states the commit it was checked against; if the two
differ, its claims need re-checking.

- The compiler is `.toolchain/truss/bin/truss`, with `truss-bootstrap` beside it. Neither is on `PATH`.
  Use the Makefile, or the path.
- The skill's scripts take the compiler from `TRUSS`:
  `TRUSS=.toolchain/truss/bin/truss sh .claude/skills/truss/scripts/try-snippet.sh FILE.truss`.
- The upstream source is in `.toolchain/src/`: the manual in `docs/language/`, example programs in
  `programs/`, the standard library in `library/`.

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

- After editing the contract or the provider, or any `package.truss`, run `make deps`. It is this
  repository's form of the skill's republish sequence: the contract and the provider are fetched,
  locked, and republished, then each consumer gets a copy of the provider's store and is locked.
- A new package has to be added to `scripts/lock.sh`, in dependency order, to get its store and lock.
  A new contract or provider also goes in the `check` target of the Makefile, and a new test in the
  suite's `package.tests`.
- The workspace size `PLAIN_HTTP_WORK_BYTES` (135328) and the request buffer size
  `PLAIN_HTTP_REQUEST_BYTES` (147456) are repeated as literals in `apps/echo-server/main.truss` and in
  the loopback test. Change them together. The offsets of the shared state at the end of the workspace
  (`WALL_AT` … `TURN_AT`) are in the provider.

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
  provider's `listen`, and `token` once `listen` passes, and that is not a defect to fix here. If a
  native build comes back, the whole provider replays under both compilers with `listen` taking scalar
  parameters and building the reactor in one private function, and an `ensures` on `token`.
- `log.truss` is split into small functions to stay inside the proof-search budget.
- The HTTP date is computed from the day count without a loop (`civil` in the provider). An earlier
  version walked the years from 1970 and took twice as long for a date in 2026.
  The guards before the subtractions in `civil` never fire, and the checker is not asked to prove that:
  the loopback test (`matches_calendar`) compares every day to the end of 9999 with a calendar walked
  one day at a time. `civil` is apart from `stamp` because proof publication rejected the two written
  as one function.
- A step loads a peer's state row once (`load_peer`) and passes the record by value to the functions
  that continue the step (`flush`, `parse`, `deliver`, `absorb`). `advance` loads it again only after a
  send, which changes the row. An earlier version loaded the row again in each of these functions, and
  a small request took 7% more CPU time. For the same reason `parse` leaves an empty input window
  alone instead of storing that it was parsed. `parse` is apart from `advance` because proof
  publication rejected `advance` once it passed the record to `flush`.
- The provider receives into the caller's request buffer, which has one input window for each
  connection, and delivers a request where it lies (`PlainRequest.start`). An earlier version received
  into the workspace and copied each request out, and that copy was a quarter of the server's time on a
  64 KiB echo. The response body is still copied once, into the output window. Sending it from the
  request buffer instead was tried and left out: it needs an operation that only an echo can use, and a
  second send that makes small replies slower.
- The provider copies response bodies with its own `copy_bytes` and `copy_same`, not with the
  standard `Bytes.copy`. The standard copy took 94% of the server's time on a 64 KiB echo. A loop with
  one plain index over slices cut to the range beforehand is about ten times faster with this compiler
  (the skill's `references/pitfalls.md` has the reduced case), so keep `copy_same` in that shape. The
  short copies in `stamp` and `dated` still use `Bytes.copy`.
- Every function that does not touch the host claims `terminates`, in the application and in the
  contract (`field`, `respond`, `date`, `drain`, `draining`). A function that calls `Env`, `Clock`,
  `LogSink`, `Signal`, or the reactor cannot, because those operations do not promise it. That is why
  `handle` in `main.truss` only routes, calls `answer`, and logs: the slicing and arithmetic live in
  `answer` and `echo`, which are proved. Keep new request logic on the proved side.

## Testing notes

- `scripts/e2e.sh` starts the server with `PORT=0` and reads the port from the `listening` log record.
- Background jobs of a non-interactive shell ignore SIGINT, so the script only sends SIGTERM.
- Use `curl --noproxy '*'` for loopback requests.

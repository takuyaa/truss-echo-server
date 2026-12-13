# truss-echo-server

An HTTP/1.1 echo server written in [Truss](https://github.com/finiteloop/truss).
It is split into a reusable HTTP server library and an echo application that uses it, each in its own package.
It is a small project meant to show what writing Truss around contracts and proofs looks like in a server that runs.

```
lib/plainhttp/server/           the HTTP server contract (contract PlainHttp)
lib/plainhttp/server/reactor/   its implementation (over the standard TcpReactor and HTTP/1 parser)
lib/plainhttp/server/tests/     library integration test (real sockets, a forked client)
apps/echo-server/               the echo application
apps/echo-server/tests/         unit tests for the application
scripts/e2e.sh                  end-to-end tests with curl and nc
```

## Usage

You need `git`, a C linker, and `rustup` or Rust 1.89 or later.
Only macOS (arm64) has been tested, and the committed lock files are for that target.
Truss has no binary distribution, so the toolchain is built into `.toolchain/` from source at a pinned commit, which takes a few minutes.

```sh
make bootstrap   # install the pinned Truss toolchain into .toolchain/
make deps        # restore dependency packages, refresh locks and proofs
make verify      # format check, source verification, tests, and e2e
make run         # build and serve on 127.0.0.1:8080
```

```sh
$ curl -i -H 'Content-Type: text/plain' -d 'hello' http://127.0.0.1:8080/echo
HTTP/1.1 200 OK
Content-Length: 5
Content-Type: text/plain
Cache-Control: no-store
X-Content-Type-Options: nosniff
Content-Security-Policy: default-src 'none'; sandbox
Date: Sun, 13 Dec 2026 09:10:15 GMT

hello
```

## API

| Method and path | Response |
| --- | --- |
| `POST /echo` | 200. Returns the request body unchanged. `Content-Type` is taken from the request, or is `application/octet-stream` when the request has none. |
| `GET /healthz`, `HEAD /healthz` | 200 `{"status":"ok"}` |
| Any other method on those paths | 405. `application/problem+json` (RFC 9457) with an `Allow` header |
| Any other path | 404 `application/problem+json` |

The library answers some requests itself, before the application sees them.

| Situation | Response |
| --- | --- |
| Malformed request | 400 |
| Request does not arrive in time | 408 |
| Body larger than 64 KiB | 413 |
| Header larger than 8 KiB | 431 |
| Request with `Transfer-Encoding: chunked` | 501 |
| Request with an `Expect` header | 417 |

## Configuration

Configuration comes from environment variables.
An invalid value is not replaced with the default: the server logs the problem and exits with status 2.

| Variable | Default | Meaning |
| --- | --- | --- |
| `ECHO_HOST` | `127.0.0.1` | IPv4 address to listen on. Use `0.0.0.0` in a container. |
| `PORT` | `8080` | Port to listen on. `0` picks a free port. |
| `ECHO_REQUEST_TIMEOUT_MS` | `10000` | Limit for receiving a whole request. Idle connections are closed after the same time. |
| `ECHO_WRITE_TIMEOUT_MS` | `10000` | Limit for sending a whole response. |
| `ECHO_SHUTDOWN_TIMEOUT_MS` | `5000` | Limit for waiting on open connections during shutdown. |

The exit status is 0 after a clean shutdown, 1 after a runtime failure (port in use, drain timeout, and so on), and 2 for an invalid configuration.

## Design

**A library and an application.**
The `PlainHttp` contract is a pull-style API in which the application owns the loop.
`next` returns one request, `respond` stages a response, and the following `next` sends it.
The application depends only on the contract, and `bind` in `package.truss` selects the implementation.

**Fixed memory.**
The library uses no callbacks and allocates nothing.
The server owns only the sockets. Requests are received into a fixed-size request buffer (144 KiB), and the send buffer and state of each connection live in a fixed-size workspace (about 132 KiB). The caller passes in both, and a request is handed to the application where it was received, without a copy.
A drain request is also recorded in the workspace, which is why `respond` and `drain` take no server argument.

**Functional core, imperative shell.**
Routing (`routing.truss`) and the parsing of configuration values (`config.truss`) are functions without I/O, so they are unit tested without a socket.
`main.truss` loads the configuration, listens, runs the loop, logs, and shuts down.
Answering a request is split the same way: `answer` builds the response, and `handle` writes the access log.

**Verification by the compiler.**
Slice bounds and contract postconditions are proved at compile time.
For example, `next` guarantees that the offsets of the request it returns satisfy `path_start <= path_end <= target_end <= head_end <= body_end <= request.len`, and the application slices the body out under that guarantee, with no bounds check.
The provider's proof is published as `package.proof`, and a consumer verifies its own code against it.

Functions that do not touch the host carry `terminates`.
For such a function the compiler proves that it always returns and that no index out of range, overflow, or failed conversion can stop it.
In the application these are routing, configuration parsing, the assembly of log fields, and the assembly of the response (`answer`).
In the contract, `field`, `respond`, `date`, `drain`, and `draining` make the same promise.
Functions that touch environment variables, the clock, log output, or sockets cannot carry it, because the standard library operations they call do not promise termination. Indexing and arithmetic in those functions are checked at run time.

**Operational properties.**

- Explicit limits: 8 KiB of headers, 64 KiB of body, 2 concurrent connections (further clients wait in the listen backlog). Memory use is fixed.
- Timeouts: a slow client (slowloris) gets 408 at the request deadline, and sending has a deadline too.
- Graceful shutdown: on SIGTERM or SIGINT the server stops accepting, answers requests in progress with `Connection: close`, and exits. Connections that outlast the deadline are closed.
- Structured logs: one JSON object per line on standard output. The access log omits the query string.
- Response headers: `Date`, `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`. Responses from `/echo`, which reflects its input, also carry `Content-Security-Policy: default-src 'none'; sandbox`.
- The default is to listen on loopback only.

## Tests

| Kind | Run with | What it covers |
| --- | --- | --- |
| Source verification | `make check` | Types, effects, bounds, proofs of postconditions, and agreement with the published proofs |
| Library integration test | `make test` | Over real sockets: keep-alive, pipelining, HEAD, split arrival, 400/405/408/413/501, idle close, drain. Known values of `Date` |
| Application unit tests | `make test` | The routing table and the parsing of configuration values |
| End-to-end | `make e2e` | Starts the built binary and runs 55 checks with curl and nc (round trips, headers, limits, concurrent connections, logs, shutdown, invalid configuration) |

## Limits

- No TLS. If you need HTTPS, terminate it in a reverse proxy in front of the server.
- No HTTP/2.
- Two connections are served at a time. This comes from the reactor in the Truss standard library (`TcpReactor`) that the server is built on.
- IPv4 only.
- Responses that the library sends itself, such as 400, 408, and 413, do not appear in the access log.
- Chunked request bodies are not supported (the server answers 501).

## License

Apache License 2.0. See [LICENSE](LICENSE).

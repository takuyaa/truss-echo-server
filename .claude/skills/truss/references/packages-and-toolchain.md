# Packages, locks, proofs, tests, and the toolchain

## Contents

- Files in a package
- Manifests
- Locks, and when one goes stale
- Local packages and the workspace
- What to run after which edit
- Proof evidence
- Tests
- Commands
- JSON diagnostics
- Finding things in the standard library

## Files in a package

| File | Role | In Git |
| --- | --- | --- |
| `package.truss` | Names the package; lists the contracts it uses and the providers bound to them. | yes |
| `*.truss` | Sources. All top-level sources of the directory compile together. | yes |
| `package.lock` | Exact dependency identities and content digests for a standalone package. | yes |
| `package.dev.lock` | The same for a package resolved through `truss.workspace`. | yes |
| `package.proof` | Published evidence that a provider satisfies its contract (text). | yes |
| `package.tests` | One test case per line. | yes |
| `packages/<id>/<version>/` | Restored copies of dependencies. A cache. | no |
| `build/<target>/` | Executables, `.proof-cache`, `.test-baseline`. A cache. | no |

## Manifests

```truss
package "word-count" {
    requires Tally from "example/tally" version "1.0.0"
    bind Tally to provider "example/tally/loop" version "1.0.0"
    requires Clock from "truss/system/clock" version "1.0.0"
    bind Clock to provider "truss/system/clock/system" version "1.0.0"
}
```

- `requires Name from "<contract id>" version "<v>"` makes a contract available under `Name`.
- `bind Name to provider "<provider id>" version "<v>"` chooses its implementation. An application or
  test binds every contract it requires. A provider `requires` the contract it implements without binding
  it, and binds the contracts it consumes.
- A function opts in with `imports Alias = Name` and then writes `Alias.operation(...)` and `Alias.Type`.
- A contract package with no dependencies is `package "id" {}`.

A test package that compiles the application's sources (`with .` in `package.tests`) repeats the
application's `requires` and `bind` lines, because it compiles the same functions.

## Locks, and when one goes stale

Every package needs a lock before it can be checked: without one, `truss check` prints "missing or stale
package.lock. Run truss lock." (checked). `truss lock --offline <dir>` resolves bundled standard-library
packages and local stores without the network (checked from a scratch directory).

The lock pins the manifest and the content of each dependency. Consequences:

- Editing a package's own sources does not stale its lock (checked).
- Editing its `package.truss`, or any byte of a package it depends on, does. A change to a contract or
  a provider therefore stales the lock of every consumer: the applications, the tests of the contract,
  and the applications' tests.
- A consumer also verifies against the provider's `package.proof`. After an edit to the provider or to
  its contract, `truss check <provider>` still passes, while `truss proof check <provider>` and
  `truss check` on every consumer print "stale package.proof or incomplete coverage" (checked).
  Re-locking the consumer does not clear it; `truss proof update` on the provider does.
- Order matters after a contract edit (checked): `truss proof update <contract>`, then
  `truss lock <provider>`, then `truss proof update <provider>`, then lock the consumers. Updating the
  provider's proof before re-locking it fails with "package inputs changed during package.proof
  update".
- A contract that declares an `opaque resource type` needs its own `package.proof` before any provider
  of it can be checked (checked). The file holds only the line `truss-proof-v1`.

The lock names its target (`target aarch64-apple-darwin` on an Apple silicon Mac). Another target
needs `--target <triple>` on `lock`, `fetch`, and the proof commands.

## Local packages and the workspace

`truss.workspace` at the root of a project maps package IDs to directories, one line per local
library package:

```text
package example/tally 1.0.0 lib/tally
package example/tally/loop 1.0.0 lib/tally/loop
```

Consumers use ordinary `requires ... version` lines and the workspace supplies the sources in place. A
workspace lock is written to `package.dev.lock`.

Two things to know beyond the manual, both checked in a scratch workspace:

- **`truss fetch` restores a package's direct dependencies only.** For a consumer whose provider is a
  workspace package, the standard-library packages that provider needs are not fetched. `truss lock`
  then fails with ".../packages/truss/encoding: No such file or directory (os error 2)", and
  `truss check` with "dependency directory is missing or contains a symbolic link". Copying the
  provider's `packages/` into the consumer's before locking fixes it (`cp -Rn provider/packages/.
  consumer/packages/`).
- **`requires X from path "../dir"` works under two conditions.** A `truss.workspace` must exist above
  the package, even an empty one; otherwise "path dependencies require a truss.workspace". And every
  manifest that names the contract must use the same form: a consumer that says `from path` while its
  provider says `version "1.0.0"` locks, then fails to check with "selected provider implements a
  different contract release". With `from path` in the provider and `from path` plus
  `bind X to provider path "../provider"` in the consumer, the package checks and runs. Use one form
  throughout a project; do not mix the two.

## What to run after which edit

| Edit | Run |
| --- | --- |
| Application source only | `truss check <app-dir>`, then `truss test <app-dir>` if it has a `package.tests` |
| A test's `main.truss` | `truss test <suite-dir> --case <name>` |
| A contract or a provider | `truss check` on that package, then the republish sequence below, then `truss proof check` on both and `truss check` and `truss test` on the consumers |
| Any `package.truss` | The republish sequence, from that package onwards |
| A new package | Lock it after everything it depends on, add a test to the suite's `package.tests`, and add the package to whatever the project uses to relock and check all of its packages |
| Before calling work done | The project's full verification: usually format check, check, proof check, tests |

The republish sequence, in dependency order (`--offline` when nothing has to be downloaded):

1. For each contract and then each provider: `truss fetch <dir>`, `truss lock <dir>`,
   `truss proof update <dir>`.
2. For each consumer (applications, test packages): restore its store, including the copy of the
   provider's `packages/` described above for a workspace provider, then `truss fetch <dir>` and
   `truss lock <dir>`.

A project with more than a couple of packages should have one script that does this. Use it when it
exists, and keep its package list complete when adding a package.

## Proof evidence

- `truss proof update <package>` checks the package and writes `package.proof`.
- `truss proof check <package>` replays the existing file against the current sources.
- `truss proof inspect <package>` replays and lists what is covered, one line per declaration:
  `checked provider operation LoopTally.spaces`, `checked support declaration LoopTally.difference`.

`truss check` on an application verifies the application's own obligations and replays the pinned
evidence of its dependencies; it does not re-derive the provider's proofs. That division is why the
provider pays the proof cost once. Publication is stricter than `truss check`; its failure modes are in
[proofs.md](proofs.md) under "Provider proofs".

`truss build <package>` keeps a `.proof-cache` beside the executable. `--replay-only` on `check` or
`build` requires the retained proof to replay and forbids fresh search (documented).

## Tests

A test is a package with its own `main`, manifest, and lock. `package.tests` in the suite directory lists
the cases, one per line:

| Line | Passes when |
| --- | --- |
| `name` | `tests/name/` builds and its executable exits 0. |
| `name run tracked` | The same, and the case is deterministic, so `--affected` may skip it when nothing changed. Fixture paths may follow `tracked`. |
| `name check` | The source and proofs check; nothing runs. |
| `name reject proof.assertion` | Checking fails with exactly that diagnostic code. Use it to pin down that a wrong program is rejected. |
| `name at <dir> ...` | The case lives in `<dir>` instead of `tests/name/`. |
| `name ... with <dir> ...` | Compile together with the top-level sources of `<dir>` (`with .` is the suite directory). That directory's `main.truss` is left out, and the case's own file wins when both have a source of the same name. |
| `name at <dir> replay` | The retained proof receipt replays. |

Two suites as they look in practice (both shapes checked with `truss test --list`): an application
whose pure functions are tested by cases that compile together with its sources, and a library
contract with an integration test that runs against the real host.

```text
<app-dir>/package.tests         parsing at tests/parsing with . run tracked
                                config at tests/config with . run tracked
<contract-dir>/package.tests    loopback at tests/loopback run
```

A test reports through its exit status. A useful convention is one distinct nonzero status per
expectation, `if width(Span { start: 2, end: 5 }) != 3 { return 1 }`, so that when a case fails the
status names the expectation.

```sh
truss test <suite-dir> --list            # preview
truss test <suite-dir> --case parsing    # one case
truss test <suite-dir> --affected        # only what changed since the last full passing run
```

What tests are for, given proofs: a proof covers every input the preconditions admit; a test exercises
one concrete sequence against the real host, or a byte-for-byte format. Prefer a contract for "always",
a test for "this exact exchange". A `reject <code>` case is the way to test that the checker refuses a
misuse.

## Commands

Where `truss` is installed depends on the project; see "The toolchain and the project around it" in
`SKILL.md`. The package argument defaults to the current directory.

| Command | Purpose |
| --- | --- |
| `truss lock [pkg] [--offline] [--target T]` | Resolve and pin dependencies. |
| `truss fetch [--locked] [--offline] [pkg ...]` | Restore dependencies into `packages/`. |
| `truss check [pkg] [--diagnostic-format=json] [--replay-only]` | Types, ownership, effects, contracts, proofs. No executable. |
| `truss build [pkg] [-o path]` | Check and emit a native executable. |
| `truss run [pkg] [-- args...]` | Build and run; returns the program's exit status. |
| `truss test [pkg] [--list [--paths]] [--affected \| --case name ...]` | Run `package.tests`. |
| `truss format [--check \| --stdout] file.truss...` | The one standard layout. `--check` exits 1 and lists files that would change. |
| `truss proof update \| check \| inspect [pkg]` | Write, replay, or describe `package.proof`. |
| `truss --help` | The full list, including `outdated`, `update`, and `batch`. |

Exit statuses seen here: 0 success, 4 for a rejected check. A program that traps at run time exits 133
on macOS (checked).

`truss-bootstrap` in the same `bin/` is the independent Rust implementation. `truss build-native`
replays the provider proofs with it, so a provider that a native build uses has to satisfy it too.
`truss-bootstrap proof check <provider>` is the test. It can reject evidence that `truss` wrote and
accepts ("stale or malformed evidence for f"); the shapes are in [proofs.md](proofs.md) under "Both
compilers must accept the proof". `truss-bootstrap check` is not a substitute: it exits 0 on providers
that either proof check rejects (all checked). A project that never builds natively has no need of
the bootstrap replay.

Two more refusals (checked):

- `truss build` on a package bound to the Rustls TLS engine (`truss/network/tls-stream/reactor/tcp`)
  prints "Rustls native import requires truss build-native" and exits 5, while `truss check` on the
  same package passes. `truss test` prints the same line for a case whose test package is bound that
  way, reports "test NAME failed", and exits 1. Such a package is built with `truss build-native`, and
  its tests have to be bound to a provider with no native engine.
- A source file that is a symbolic link is not read: `truss check` prints "could not read package
  sources or allocate source storage". A dependency store with a link in it gives "dependency
  directory is missing or contains a symbolic link". Share sources between packages by copying.

## JSON diagnostics

`--diagnostic-format=json` on `check` or `build` prints one object on standard error for a source
checker failure (checked):

```json
{"code":"proof.call-precondition","message":"call precondition is not established",
 "primary":{"file":"main.truss","start":210,"end":219,"line":7,"column":2},
 "related":[{"file":"main.truss","start":96,"end":122,"line":3,"column":5}],
 "goal":"requires index < input.len","affine_facts":[],"goal_evaluation":"reduced-false"}
```

`primary` is where the failure is reported, `related` the other half (the `requires` clause, the return
site, the loop), and `goal` the source text of the failed clause or null. `start` and `end` are byte
offsets; `line` and `column` start at one. Setup failures such as a stale lock stay plain text. The
compiler reports one failure per run, so fix and re-run.

## Finding things in the standard library

`PREFIX` is the directory above the compiler's `bin/`.

- Index by task: `PREFIX/share/truss/library/README.md`, and `docs/language/reference-library.md` in
  the upstream repository.
- Package ID to source: `truss/<path>` is `PREFIX/share/truss/library/<path>/`. The contract is the
  `.truss` file at that level and its `README.md` explains the guarantees. Providers are subdirectories
  whose name is the last segment of the provider ID (`inline`, `system`, `local`, `http-one`, ...).
- The restored copies a package actually compiles against are under its own `packages/`, laid out as
  `packages/truss/<path>/<version>/`. Read those when a diagnostic points into `packages/`.
- Complete programs that use the library: `programs/` in the upstream repository (`http-client`,
  `service-daemon`, `directory-manifest`, `parallel-pipeline`, `sqlite-tool`, `web-database`,
  `checked-store`, `frame-check`).
- A provider with a different implementation per target uses `variant "<triple>" path "<dir>"` lines.
  Authoring one is outside this skill; the upstream skill at
  `PREFIX/share/truss/skills/truss-package-author/SKILL.md` covers it.

Before writing a helper, look for it here. The library contracts a package already uses are the
`requires` lines of its `package.truss`.

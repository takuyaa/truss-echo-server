---
name: truss
description: Write, read, fix, and prove code in Truss, the contract-and-proof systems language (.truss sources, package.truss, package.lock, package.proof, package.tests, truss.workspace). Use for any work on .truss files - adding or changing functions, contracts (requires, ensures, terminates, effects), providers, loop invariants, tests, or dependencies - and whenever truss check, truss proof update, truss test, or a project command that wraps them fails with messages such as "source verification failed", "undeclared effect or conflicting borrow", "could not derive a required package.proof witness", "stale or malformed evidence", or "missing or stale package.lock". Truss is too new to know from memory and Rust-shaped guesses do not compile, so load this before writing even a few lines of Truss.
---

# Truss

Truss is a systems language in which a function's contract (`requires`, `ensures`, `terminates`,
`effects`) is checked by the compiler for every admitted input. Code that looks right and runs right can
still be rejected because a fact was never stated. The compiler is the authority; this skill is a map to
it.

## What is verified, and against what

Everything here was written against `truss 1.0.0` built from commit
`281b9611f459b8e43b5934046649de40edeff162` of the upstream repository,
`https://github.com/finiteloop/truss`. Claims carry one of three standings:

- **checked** - reproduced with that compiler while writing this skill. `examples/` and every row marked
  checked in the references are in this class.
- **observed** - met in real work and not yet reduced to a minimal case. One entry is in this class
  now, on growing a representation, in [references/proofs.md](references/proofs.md). The others that
  started here were reduced, and several changed when they were. Treat an observed entry as a lead to
  reduce, not a rule.
- **documented** - taken from the upstream manual and not executed here.

`truss --version` prints the release, and a project that builds the compiler from source records the
commit it builds. If either differs from the above, treat every claim as a hypothesis and re-check the
ones you rely on with `scripts/try-snippet.sh`. Truss is a prototype and changes quickly.

## Where the truth lives

| Need | Read |
| --- | --- |
| Syntax, types, operators, ownership, errors, effects | [references/language.md](references/language.md) |
| Contracts, loops, quantifiers, why a proof fails | [references/proofs.md](references/proofs.md) |
| Manifests, locks, `package.proof`, tests, CLI, the standard library | [references/packages-and-toolchain.md](references/packages-and-toolchain.md) |
| A diagnostic you do not understand, or a form that will not parse | [references/pitfalls.md](references/pitfalls.md) |
| Runnable syntax tour | [examples/basics/main.truss](examples/basics/main.truss) |
| Runnable contracts and loop proofs | [examples/proofs/main.truss](examples/proofs/main.truss) |
| A contract and a provider that pass proof publication | [examples/provider/](examples/provider/provider.truss) |
| The full manual (17 chapters and three reference appendices) | `docs/language/` in the upstream repository |
| Working code for a library feature | the standard library sources, and `programs/` in the upstream repository |
| Target variants and publishing a release | the upstream `truss-package-author` skill |

## The toolchain and the project around it

This skill is about the language and the `truss` toolchain, and it names no project. Three things
come from the project you are working in; look for them in its own instructions (`CLAUDE.md`,
`AGENTS.md`, a README, a Makefile):

- **Where the compiler is.** Commands here are written as `truss ...`. If `truss` is not on `PATH`,
  use the path the project gives, and pass it to this skill's scripts as `TRUSS=/path/to/truss`.
- **Wrapper commands.** A project with several packages usually has one command that relocks and
  republishes them in dependency order, and one that runs every check. Prefer those to the single
  steps given here; the steps say what such a command has to do.
- **Layout and decisions.** Which directory is which package, and what was decided and why.

With `PREFIX` the directory above the compiler's `bin/`:

| What | Where |
| --- | --- |
| Standard library sources and their READMEs | `PREFIX/share/truss/library/` |
| The upstream `truss-package-author` skill | `PREFIX/share/truss/skills/truss-package-author/SKILL.md` |
| The manual and the example programs | `docs/language/` and `programs/` of a source checkout, if the project keeps one; otherwise `https://github.com/finiteloop/truss/tree/281b9611f459b8e43b5934046649de40edeff162` |

In this skill, `scripts/`, `references/`, and `examples/` are relative to the directory this file is
in.

## Work by task

**Read Truss.** Start from the contract, not the body: a caller may rely only on the callee's
`requires`/`ensures`/`effects`. For an imported name such as `S.next`, find the alias in the function's
`imports S = Store` clause, the package ID in `package.truss`, and the contract source (library ID
`truss/x/y` is `PREFIX/share/truss/library/x/y/`).

**Write Truss.** Find the nearest working example first: the project's own sources, then `examples/`,
then the standard library. Copy its shape. Do not transliterate Rust, Go, or Swift; the table below shows
how much of that fails. When unsure whether a form exists, settle it in seconds:

```sh
sh scripts/try-snippet.sh /path/to/snippet.truss        # check
sh scripts/try-snippet.sh /path/to/snippet.truss run    # check, run, print exit status
sh scripts/try-snippet.sh /path/to/snippet.truss json   # machine-readable diagnostic
```

A pass prints `check: ok`; a rejected check exits 4 with the diagnostic.

A snippet is checked as an application. Code inside an `implementation` is held to stricter rules
(every function proved free of traps, no `wrapping_*`, limits on constructors), so settle a provider
question with the provider form of the script:

```sh
sh scripts/try-provider.sh CONTRACT.truss PROVIDER.truss
```

It checks and publishes the pair, then replays the proof with `truss-bootstrap`, the compiler native
builds use. The two disagree on some shapes, so a provider meant for a native build needs both.

**Fix a failed check.** Follow the loop in the next section.

**Prove something.** Read [references/proofs.md](references/proofs.md) before adding clauses. State the
promise at the call site you care about, then work backwards to the helper that must supply it.

**Change packages or tests.** Read
[references/packages-and-toolchain.md](references/packages-and-toolchain.md). After any edit to a
contract, a provider, or a `package.truss`, the locks and the published proofs of the packages that
depend on it are stale; "What to run after which edit" there gives the order.

## The check loop

1. Check the smallest package that contains the edit: `truss check <package-dir>`.
2. The compiler stops at the first failure. Read its location and, for a proof failure, the clause it
   prints. Add `--diagnostic-format=json` when you want the `code`, the failed `goal`, and the `related`
   span (the return site, the loop, or the `requires` clause).
3. Classify the failure before editing, using [references/pitfalls.md](references/pitfalls.md): parse or
   name error, type, effect or borrow, ownership, proof obligation, stale lock, or proof publication.
4. Make one change that addresses that class, and check again.
5. When the package checks: relock and republish in dependency order if a contract, a provider, or a
   manifest changed, then `truss test <suite-dir>` for the suites it can affect, and the project's
   full verification before calling the work done. `truss format` rewrites sources in the one standard
   layout.
6. A provider is done when `truss proof check <provider-dir>` passes and its consumers check. A native
   build (`truss build-native`) replays the proof with `truss-bootstrap` as well, and that compiler
   rejects some bodies `truss` accepts ("stale or malformed evidence for f"). Hold a provider to that
   second replay only when the project builds it natively. The shapes and their fixes are in
   [references/proofs.md](references/proofs.md) under "Both compilers must accept the proof".

Stop conditions, because a proof search can absorb unlimited attempts:

- After three different attempts at the same obligation, stop editing the real code. Reduce the problem
  to a snippet of a few lines, check it with `try-snippet.sh`, and read the matching section of chapter 10
  of the manual (`docs/language/10-proving-a-contract.md`).
- If the reduced case still fails and the manual does not cover it, report the exact diagnostic, the
  reduced case, and what was tried. That report is a better outcome than a contract quietly made weaker.

## What a passing check must not cost

These moves make the checker pass by removing what it was protecting. Do not make them without saying
so and getting agreement, because each one changes what callers and reviewers can rely on:

- deleting or weakening an `ensures`, a `requires` on a caller-visible function, or a loop `invariant`;
- removing `terminates` to turn proof obligations back into runtime traps;
- replacing checked arithmetic with `wrapping_*` to silence an overflow obligation;
- deleting a failing test case, or changing its expected exit status to match the bug.

Strengthening is always available instead: a guard before the risky operation, a `requires` that the
callers can actually meet, or an exact `ensures` on a helper.

## The language on one page

Checked against the compiler named above; see [examples/basics/main.truss](examples/basics/main.truss).

```truss
const LIMIT: UInt16 = 300                                   // package level only

record Span { start: UnsignedWord, end: UnsignedWord }
enum Token { Word(Span), Number(UInt16), End }

function classify(input: &Slice<UInt8>) -> Token            // borrowed, read-only view
    effects { read(input) }                                 // required to read through a parameter
{
    if input.len == 0 { return Token.End }                  // Enum.Variant; bare End also works here
    let mutable at: UnsignedWord = 0                        // indexes and lengths are UnsignedWord
    while at < input.len {
        if input[at] < '0' or input[at] > '9' {             // 'c' is a UInt8 code; and / or
            return Word(Span { start: 0, end: input.len })
        }
        at = at + 1                                         // no += and no for loop
    }
    Number(UInt16(input[0] - '0'))                          // explicit conversion; last expression is the value
}

function main() -> UInt8 {                                  // the result is the process exit status
    let text = "42"                                         // a string literal is bytes
    match classify(&text) {                                 // every variant needs an arm
        Number(value) => if value == 4 { 0 } else { 1 },
        Word(_) => 2,
        End => 3,
    }
}
```

Forms from other languages that this compiler rejects (all checked):

| Not Truss | Truss |
| --- | --- |
| `fn`, `struct`, `let mut` | `function`, `record`, `let mutable` |
| `&&`, `\|\|`, `!flag`, `not flag` | `and`, `or`, `flag == false` |
| `%`, `x += 1`, `value as UInt8` | `modulo`, `x = x + 1`, `UInt8(value)` |
| `0x10` | decimal literals only; `'A'` for a character code |
| `for`, `break`, `continue` | `while` with an explicit condition, or `return` |
| `Ok(v)`, `Err(e)` | `Success(v)`, `Error(e)`; `Some(v)`, `None` are the same |
| `values.len()` | `values.len` |
| `(UInt8, UInt8)` tuples, `usize` | a `record`, `UnsignedWord` |
| `_ => ...` as a catch-all arm | one arm per variant (`Error(_)` may discard a payload) |
| a second `let x` in the same scope | a new name |
| `let view = &values[a..b]` | pass `&values[a..b]` directly as the argument |
| comparing `UInt8` with `UInt16` | convert one side explicitly |

## Proof rules worth holding in mind

1. **A caller sees a contract, never a body.** Given `function half(v: UInt8) -> UInt8 { v / 2 }`, a
   caller that writes `let h = half(10)` and then `proof { assert h == 5 }` is rejected with
   `proof.assertion`: without an `ensures`, `h` is an unknown `UInt8`. Most failed proofs are a missing
   or inexact `ensures` on a helper.
2. **`terminates` is a promise of no trap.** With it, every index, range, subtraction, overflow, and
   conversion in the body becomes a proof obligation, and every reachable loop needs `decreases`.
   Without it, in an application, they are checked at run time and trap (exit status 133 on macOS).
   In a provider the obligation is there either way: an unguarded `a - b` in any function of an
   `implementation` fails with "could not derive a required package.proof witness".
3. **A loop is opaque except for its invariants.** After the loop the checker knows the invariants and
   the negated condition, nothing else. Write one `invariant` clause per line so the diagnostic names
   the one that failed.
4. **Effects are permissions, postconditions are promises.** `write(output)` allows any write; only an
   `ensures` says which bytes changed.
5. **`proof { assert ... }` is the probe.** It is erased from the executable. Use it to find the first
   point where the checker stops knowing what you believe.

## Keeping this skill true

When the compiler contradicts this skill, the compiler is right. Fix the line here in the same change.
Record a new language-level surprise in [references/pitfalls.md](references/pitfalls.md) with its
standing (checked, observed, or documented) and the diagnostic text.

Keep the skill free of the project it is used in. A path, a command, a function name, or a decision of
one codebase goes in that project's own instructions, not here: such a line is wrong in every other
project and goes stale in its own as soon as the code changes. When real code shows a rule, reduce it
to a few lines with `try-snippet.sh` or `try-provider.sh` and record the reduced case.

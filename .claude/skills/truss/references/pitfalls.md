# Diagnostics and pitfalls

Look a message up here before changing code. The compiler's parse and name errors are terse and often
name a symptom rather than the cause, so this file maps each message to the causes actually seen.

Standing: every entry is **checked** (reproduced from a minimal case with the toolchain named in
`SKILL.md`) unless it says **documented**. The entries first met in real work were reduced afterwards,
and several turned out narrower or different from how they first looked; the text gives the reduced
cause.

## Contents

- Messages from parsing and name resolution
- Messages from type, effect, borrow, and ownership checks
- Messages from proof checking
- Messages from packages and proof publication
- Limits and surprises without a tidy message
- Adding to this file

## Messages from parsing and name resolution

All checked. These have no location or a location at the first token the parser could not place.

| Message | Causes seen | Write instead |
| --- | --- | --- |
| `malformed input or unrepresentable token count` (no file or line) | A character the language does not have: `%`, a lone `!`, a hex literal `0x10`. | `modulo`, `flag == false`, a decimal literal. Search the edited lines for the character; the compiler will not point at it. |
| `invalid function declaration` | `fn`, `struct`, or another unknown word at top level; a tuple in a signature such as `-> (UInt8, UInt8)`. Also a declaration in a block that does not take it: `record` or `const` inside `contract { }`; `enum`, `private enum`, or a `record` without `private` inside `implementation { }`; a signature naming a type declared at the top level of a provider's source file. | `function`, `record`; return a `record`. Put a contract's records and constants at the top level of the contract's file. In an implementation use `private record`; an enum has to come from the contract's file. |
| `invalid expression or statement` | `let mut`; `&&` or `\|\|`; `x += 1`; `value as UInt8`; an unknown type name such as `usize`; a second `let` of a name already bound in the scope; `const` inside a function; a reserved word used as a name (`from`); `if` branches of different types (`source.5`). | `let mutable`; `and` / `or`; `x = x + 1`; `UInt8(value)`; `UnsignedWord`; a new name; a package-level `const`; another identifier; the same type in both branches. |
| `unknown local or function` (`source.6`) | A name that does not exist, which includes keywords from other languages read as names: `for`, `break`, `continue`, `not`, `Ok`, `Err`. Also names that exist but are out of reach: a contract's record written bare in a consumer (`Pair { ... }`); a contract's constant in a consumer, bare or as `K.LIMIT`; a `const`, `function`, or `record` declared at the top level of a provider's file and used inside its `implementation`; a `wrapping_*` name that does not exist (`wrapping_sub`). | `while`; restructure the loop condition or `return`; `== false`; `Success` / `Error`. `K.Pair { ... }` through the `imports` alias; repeat the constant as a literal; declare it inside the `implementation` block; `wrapping_subtract`. |
| `invalid package binding or provider signature` (`source.16`) | Method-call syntax on a value: `values.len()`. A dot followed by a call is read as a call through an `imports` alias. A signature that names `K.Type` on a function without `imports K = ...`. A `record` field, or a `representation` field, whose type is another contract's record or enum (`pair: C.Pair`, `value: Clock.ClockReading`). | `values.len`. Add the `imports` clause even when the body never calls the contract. Copy the scalar fields instead of embedding the contract's type. |
| `ambiguous variant or invalid match` (`source.13`) | A `match` missing a variant; a catch-all `_ =>` arm; a bare variant whose name belongs to two enums in scope (`enum Step { Go, Wait }` and `enum Other { Go, Stop }`, then `let step = if ready { Go } else { Wait }`). | One arm per variant; give the binding an explicit type (`let step: Step = ...`) so the variant resolves. |
| `invalid or recursive aggregate layout` (`source.12`) | A record of more than 15 words, reported at the declaration; see "Limits" below for how words are counted. Also a `representation` field that names another contract's type without the contract (`value: ClockReading`). | Fewer fields, or keep the state in caller-supplied bytes. |
| `invalid constant expression, arithmetic overflow, or dependency cycle` (`source.14`) | A contract's constant used as an array size in a consumer: `[UInt8; C_BYTES]` or `[UInt8; K.C_BYTES]`. | A local `const` or a literal with the same value; keep the copies in step. |

## Messages from type, effect, borrow, and ownership checks

| Message and code | Causes | Fix |
| --- | --- | --- |
| `type mismatch or integer literal out of range` (`source.type-mismatch`) | Operands of different integer types (`UInt8 == UInt16`, a `UInt8` loop index compared with `input.len`); a literal too large for its type (`let x: UInt8 = 300`). Checked. | Convert one side explicitly. Slice indexes and lengths are `UnsignedWord`. |
| `undeclared effect or conflicting borrow` (`source.undeclared-effect`) | Reading or writing through a borrowed parameter, or calling the host, without the matching `read(p)`, `write(p)`, `host_io`, or stream effect. Reported at the access. Checked. | Add the effect to the function, and to its callers where they forward the same parameter. |
| the same message (`source.loan-conflict`) | Two borrows in one call that may overlap, at least one mutable: `f(&mutable v[0..3], &mutable v[2..4])`. Checked. | Make the ranges provably disjoint, or split the call. |
| the same message (`source.effect-or-loan`) | Binding a borrow to a local: `let rest = &input[a..b]` or `let view = &mutable values`. Checked. | Pass the borrow expression directly as the argument, at every call that needs it. |
| `owned resource must be released or transferred before it is discarded` (`source.22`) | An owner (`ByteRegion`, `Storage`, file, socket, task, or a record holding one) reaches the end of a path without being released, returned, or moved. Reported at its binding. Checked. | `defer M.release(owner)` right after acquiring it (checked), or release or return it on every path including early returns. |
| `value or field may be uninitialized after a move` (`source.20`) | Using an owner after it was moved, for example releasing it twice. Reported at the second use. Checked. | Move it once. Borrow it (`&owner`) for uses that should not consume it. |

Related ownership rules from the manual (documented): after `defer` the owner cannot be moved again;
`try` inside an argument list after an owner was already moved into that call is rejected, so do the
fallible step first.

## Messages from proof checking

The table of proof codes (`proof.assertion`, `proof.call-precondition`, `proof.postcondition`,
`proof.loop-invariant-entry`, `proof.loop-invariant-back`, `proof.loop-measure-missing`,
`proof.loop-measure-not-decreasing`, `proof.unestablished`) is in [proofs.md](proofs.md) under
"Diagnostics for failed obligations", with what each one points at.

Two more:

- `malformed or unsupported proof expression`: a clause uses something outside the proof language.
  Checked causes: division in an `ensures` (`result == value / 2`), and a call to an ordinary function
  (`ensures result == twice(twice(value))`). Restate with multiplication, describe the result by cases,
  or state the property directly.
- `source verification exhausted its proof-search budget` (`proof.budget`, reported at the function
  name with no goal): too many paths through one function. The reduced case is eight statements of the
  form `if input[3] == 32 { count = count + 1 }` in a row; seven check, eight do not, with or without
  any `ensures` or `terminates`. Each `if` doubles the paths and each path carries the index
  obligation. Eight `if`s over a scalar with no indexing check fine, as do twelve `if` expressions
  assigned in sequence. Two fixes both check: a loop with an invariant, or private functions with exact
  `ensures` (`one` returns at most 1, `four` adds four calls and returns at most 4, the caller adds two
  `four`s).

## Messages from packages and proof publication

| Message | Cause | Fix |
| --- | --- | --- |
| `missing or stale package.lock. Run truss lock.` | No lock yet, the manifest changed, or a dependency's bytes changed (including a workspace package you just edited). Checked. | `truss lock <dir>`, with `--offline` when every dependency is bundled or already in the store. After an edit to a dependency, relock in dependency order, or run the project's command for it. |
| `package.proof does not support these declarations yet`, then a line naming `f` (`source.206`, exit 4) | A provider function uses something proof publication cannot record. Reduced causes: a `wrapping_*` operation anywhere in an implementation, even in an unused private function; and, for a resource whose representation holds another contract's resource, a constructor built in a private function or taking a record parameter, or an operation that borrows the resource with `&` and does anything but forward to one operation of the nested resource (including not using it). | See "Provider proofs" in [proofs.md](proofs.md) for each case and what to write instead. |
| `package.proof: stale or malformed evidence for f`, from `truss-bootstrap proof check` | `truss` wrote the evidence and accepts it; the bootstrap compiler derives a different one for `f`. Only a native build (`truss build-native`) runs this replay. Reduced causes, each in a function with no `ensures`: returning a zero-argument import call; reading a field of a by-value record parameter, or of a lower contract's record held in a local; a private function that returns a lower contract's record, even as a plain literal; a constructor with the import call written in the literal. | An `ensures` on `f`, a tautology if nothing else is true (`ensures result or result == false`); for the constructor, one private function that returns the nested resource. [proofs.md](proofs.md), "Both compilers must accept the proof". |
| the same message with no function named (exit 1) | The provider implements a contract that declares an `opaque resource type`, and the contract's package has no `package.proof`. | `truss proof update <contract dir>` first; it writes a file holding only `truss-proof-v1`. |
| `could not derive a required package.proof witness`, then a line naming `f` (`source.209`) | `f`, in a provider, has an obligation that cannot be proved. A provider function must be proved free of traps whether or not it says `terminates`, so an unguarded `a - b` is enough. The other cause is a contract `ensures` the body does not establish. Private and unused functions count. | A guard, a `requires` on a private helper, an exact `ensures` on the helper the result comes from, or a run-time re-check in the public operation. Examples in [proofs.md](proofs.md), "Provider proofs". |
| `stale package.proof or incomplete coverage` | A provider or its contract changed after `truss proof update`. `truss proof check <provider>` prints it, and so does `truss check` on every consumer; `truss check <provider>` alone still passes. Re-locking the consumer does not help. | `truss proof update` on the provider, then lock the consumers. |
| `package inputs changed during package.proof update` | `truss proof update <provider>` after its contract changed, before the provider was locked again. | `truss lock` the provider, then `truss proof update`. |
| `missing or stale package.lock, or dependency package.proof pin mismatch. Run truss lock.` | A dependency in the consumer's `packages/` store changed. | `truss lock`; if the next message is the stale-proof one, update the provider's proof. |
| `missing required dependency package.proof` | A provider in the store has never had its proof published. | `truss proof update` on the provider. |
| `.../packages: No such file or directory (os error 2)` from `truss lock`, or `dependency directory is missing or contains a symbolic link` from `truss check` | The consumer's `packages/` store lacks a package that a workspace provider depends on. `truss fetch` restores the consumer's direct dependencies and does not follow the provider's. | Copy the provider's `packages/` into the consumer's before locking. |
| `Rustls native import requires truss build-native` | `truss build` (exit 5) or `truss test` (exit 1, after "test NAME") on a package bound to the Rustls TLS engine. `truss check` on it passes. | `truss build-native`, which also replays the provider proofs with `truss-bootstrap`. Bind test packages to a provider with no native engine. |
| `could not read package sources or allocate source storage` | A source file of the package is a symbolic link. | Copy the file. |
| `path dependencies require a truss.workspace` | `requires X from path "../dir"` with no `truss.workspace` above the package. An empty workspace file is enough. | Add the file, or use the workspace map with a `version` line. |
| `selected provider implements a different contract release` | The consumer names the contract `from path` while the provider it binds names the same contract by `version` (or the reverse). | Use the same form in both manifests, and one form throughout a project. |

## Limits and surprises without a tidy message

- **A record is limited to 15 words**, and a field is a word whatever its width: fifteen `UInt8` fields
  check and sixteen are rejected, the same as with `UInt64`. A nested record counts its own fields (two
  eight-field records in one outer record are rejected). An opaque resource from another contract
  counts the words of its representation: `TcpReactor.Reactor` takes nine. An array field does not
  multiply the count (`bytes: [UInt8; 64]` plus one more field checks), and a local array such as
  `let large: [UInt8; 258] = [255; 258]` is unaffected. The message is `invalid or recursive aggregate
  layout`, at the declaration. Keep large state in caller-supplied bytes and pass offsets.
- **A `forall` guarded by its own index does not survive a loop.** State a window with an offset
  instead; see "Bounded quantifiers" in [proofs.md](proofs.md) (checked).
- **Variant names can repeat across enums.** A user `enum SumError { Overflow }` coexists with the
  built-in `ArithmeticError.Overflow`; the expected type picks the right one, and `SumError.Overflow`
  disambiguates where there is none (checked).
- **A `record` cannot have a field whose type is a contract's record.** `record Wrap { pair: C.Pair }`
  in a consumer is rejected with `source.16`. Copy the scalar fields into the record instead.
- **What a consumer can reach from a contract's file.** Records through the alias (`K.Pair { ... }`);
  enum variants bare (`Left`, in a `match` or as an argument); constants not at all. So a size the
  contract publishes is repeated as a literal or a local `const` in each consumer.
- **A provider's source file has one scope that counts: the `implementation` block.** `const`,
  `private function`, `private record`, `representation`, and `external function` go inside it. A
  `const`, `function`, or `record` at the top level of the provider's file is not visible inside the
  block, and an implementation cannot declare an enum at all, so a provider's enums are the contract's.
- **`imports` is needed for types, too.** `function low(pair: K.Pair) -> UInt8` needs
  `imports K = ...` even though the body never calls `K`.
- **Passing a literal to a contract call.** `let s = "..."` then `&s`, or `&"..."` inline, both work.
  `let s = &"..."` then passing `s` is rejected with `source.effect-or-loan` at the call, as is any
  borrow bound to a local.
- **Enum variants resolve from the expected type.** A bare variant is ambiguous only when two enums in
  scope share its name; then annotate: `let step: Step = if ready { Go } else { Wait }`. With one
  candidate enum the annotation is not needed.
- **A runtime trap exits with status 133 on macOS** and prints nothing. In an application, a function
  without `terminates` can trap on an out-of-range index, range, subtraction, overflow, or conversion.
  In a provider the same function does not get that far: publication requires every function to be
  proved free of traps. Deferred cleanups do not run on a trap.
- **The shape of a loop decides how fast it runs.** There is no bulk copy: no built-in, no host
  operation, and no optimization setting on `truss build`. A loop that indexes both slices with one
  plain local, `destination[i] = source[i]`, over arguments the caller already cut to the range
  (`copy_same(&mutable d[at..at + n], &s[offset..offset + n])`), stays in registers: 7 instructions and
  0.45 ns a byte on Apple silicon. An expression inside the subscript,
  `destination[at + index] = source[offset + index]`, goes through the stack instead: about 50
  instructions and 5 ns a byte. The standard `Bytes.copy` is written that way, and unrolling by hand
  with `[i + 1]` is as slow. Binding the sum to a local first, or advancing two locals, lands in
  between (1.2 to 1.4 ns). For more than a few hundred bytes, slice at the call and copy with one index
  (checked, timing 3000 copies of 64 KiB).
- **`UInt16(a * b)` multiplies first, at the operand width.** Convert the operands, not the product
  (documented and exercised in `examples/proofs`).
- **The compiler reports one error per run.** Do not infer that the rest of the file is clean.
- **Proof terms are not expressions.** An ordinary function cannot be called inside `ensures` to say
  what the result is (checked). State the property directly; the manual's `model function` is the
  proof-level way to name a computed value (documented).
- **`terminates` is contagious downwards.** A `terminates` function that calls one without the claim
  fails with `proof.unestablished` at the caller's name (checked). Add `terminates` to the callee and
  prove it there.

## Adding to this file

Add an entry when the compiler surprises you in a way the next person would also hit. Give the message
exactly as printed, the smallest cause you can isolate, the fix, and the standing. Reduce it with
`scripts/try-snippet.sh` when you can and mark it checked; otherwise mark it observed, and expect the
reduced cause to differ from the first guess. A provider-side limit needs a contract package and a
provider package side by side; "Reducing a provider failure" in [proofs.md](proofs.md) gives the
layout.

Keep this file about the language and the toolchain. Facts about one codebase (which constant is
repeated where, why its state lives where it does, which command relocks its packages) belong in that
project's own instructions. Name functions and types from the reduced case, not from the code where
the surprise was first met.

# Truss language reference

A condensed map of the language. Standing is marked where it matters: **checked** forms were compiled with
the toolchain named in `SKILL.md`; everything else in this file is **documented** in the upstream manual
(`docs/language/` in the upstream repository), whose chapter is named at the end of each section.

## Contents

- Program shape
- Bindings, constants, and literals
- Types
- Operators and integer operations
- Control flow
- Records and enums
- Option, Result, and try
- Borrowing and slices
- Ownership, moves, and defer
- Effects
- Contracts, providers, and imports
- Generics and storage
- Concurrency
- Reserved words

## Program shape

A package is a directory with a `package.truss` manifest and `.truss` sources. All top-level sources in
the directory compile together; there are no per-file imports. An application starts at
`function main() -> UInt8`, which takes no parameters, has no precondition, and whose result is the exit
status. Comments are `//` and nestable `/* */`. (Chapters 1 and 3.)

A function signature lists its clauses between the result type and the body. The manual's usual
order:

```truss
function name(parameters) -> Result
    imports Alias = Contract
    effects { read(input), write(output), host_io }
    requires ...
    ensures ...
    terminates
{
    body
}
```

The body's last expression is the result. `return value` leaves early. A function that returns `()` can
end with a statement.

## Bindings, constants, and literals

- `let name = expression`, `let name: Type = expression`, `let mutable name: Type = expression`.
- `const NAME: Type = value` at package level only. A `const` inside a function is rejected (checked).
  A constant declared in a contract's file is visible to that contract's providers and not to its
  consumers: there `[UInt8; C_BYTES]` is rejected with "invalid constant expression, arithmetic
  overflow, or dependency cycle" and `C_BYTES` in an expression with "unknown local or function"
  (checked). A consumer repeats the value as a literal or a local `const`, and the copies have to be
  changed together.
- A name cannot be bound twice in one scope (checked).
- Integer literals are decimal and take their type from context; `0x10` is rejected (checked). A literal
  must fit its type.
- `'A'` is the numeric code of one ASCII character, usable as a `UInt8`.
- `"text"` is a sequence of bytes. `let text = "abc"` then `&text`, `text.len`, `text[0]`, and
  `&text[0..2]` all work (checked). `&"abc"` lends a literal inline. Escapes: `\n`, `\r`, `\t`, `\0`,
  `\"`, `\\`. Host paths passed to the Files provider end in `\0`.

## Types

| Form | Meaning |
| --- | --- |
| `()`, `Bool` | Unit, and `true` / `false`. |
| `UInt8` `UInt16` `UInt32` `UInt64`, `Int8` `Int16` `Int32` `Int64` | Fixed-width integers. |
| `UnsignedWord`, `SignedWord` | Word-sized integers (64 bits on the supported targets). Slice lengths and indexes are `UnsignedWord`. |
| `[Element; N]` | Fixed-length array that owns its elements. `[0; 4]` repeats a value; `[1, 2, 3]` lists them. `values.len` is a field, not a call. |
| `&Slice<Element>`, `&mutable Slice<Element>` | Read-only and exclusive writable views. |
| `&Record`, `&mutable Record` | Borrowed records. |
| `Option<Value>` | `Some(value)` or `None`. |
| `Result<Value, Failure>` | `Success(value)` or `Error(failure)`. |
| `Storage<Element>`, `ByteRegion` | Owners of runtime-sized memory. |
| `Channel<E>`, `Sender<E>`, `Receiver<E>`, `Mutex<State>` | Owned concurrency handles. |
| `Alias.Type` | A public type of an imported contract, for example `S.Server`. |

There are no tuples (checked) and no implicit conversions: operands of arithmetic and comparison have
the same type (checked: `UInt8 == UInt16` is `source.type-mismatch`).

## Operators and integer operations

From strongest to weakest binding, left-associative: `* / modulo`, then `+ -`, then `< <= > >=`, then
`== !=`, then `and`, then `or`. `and` and `or` short-circuit, so a left operand can guard the right one:
`input.len > 0 and input[0] == 10`. There is no `!` or `not`; write `flag == false` (checked).
There are no compound assignments (checked).

Ordinary arithmetic and `UInt16(value)` conversions trap when the result does not fit. Division and
`modulo` trap on a zero divisor. Signed division leaves a nonnegative remainder (`-7 / 3 == -3`,
`-7 modulo 3 == 2`).

| Intent | Operation |
| --- | --- |
| The value must fit | `a + b`, `UInt16(value)` |
| Handle failure as a value | `checked_add`, `checked_subtract`, `checked_multiply`, `checked_negate`, `checked_divide`, `checked_modulo`, `checked_convert<T>(value)`; each returns a `Result` whose error is an `ArithmeticError` (for example `ArithmeticError.Overflow`) |
| Keep the low bits | `wrapping_add`, `wrapping_subtract`, `wrapping_multiply`, `wrapping_negate` |
| Same bits, other signedness | `reinterpret_bits<T>(value)` |
| Bits | `bitwise_and`, `bitwise_or`, `bitwise_xor`, `bitwise_not`, `shift_left`, `shift_right` (the count is an `UnsignedWord` below the width) |

Widen before multiplying: `UInt16(width) * UInt16(height)`, not `UInt16(width * height)`, which
multiplies at `UInt8` (checked in `examples/proofs`). (Chapter 3 and `reference-language.md`.)

## Control flow

- `if condition { } else if other { } else { }`. The condition is a `Bool`; parentheses are allowed but
  not needed. As an expression, both branches have the same type.
- `while condition { }` is the only loop. There is no `for`, `break`, or `continue` (checked). Leave a
  loop by making the condition false or by `return`.
- `match value { Variant(payload) => expression, Other => { statements }, }`. Every variant needs an
  arm; a catch-all `_ =>` arm is rejected with "ambiguous variant or invalid match" (checked). A payload
  can be discarded with `Variant(_)`.
- The manual ends a `match` used as a statement with `;` before the next statement. Both spellings
  checked here; follow the manual and the formatter. An arm with nothing to do is an empty block:
  `None => {},` (checked).
- Arguments are evaluated left to right. An indexed assignment checks its destination before evaluating
  the value.

## Records and enums

```truss
record Position { row: UInt8, column: UInt8 }
enum Reading { Missing, Found(Position), UnknownTag(UInt8) }

let position = Position { column: 9, row: 12 }     // fields by name, any order
let reading: Reading = Found(position)             // constructor inferred from the expected type
let missing = Reading.Missing                      // qualified: no expected type to infer from
```

Records are nominal. A mutable binding allows `position.row = 1`. Payload-free enums of the same type
compare with `==` and `!=`; enums with payloads need a `match`. Variant names are resolved from the
expected type. With one enum that has the variant, `let step = if ready { Go } else { Wait }` needs no
annotation. When a second enum in scope also has a `Go`, the same line is rejected with "ambiguous
variant or invalid match", and a type on the binding resolves it:
`let step: Step = if ready { Go } else { Wait }` (both checked). (Chapter 4.)

## Option, Result, and try

`Option<V>` is `Some(value)` / `None`. `Result<V, F>` is `Success(value)` / `Error(failure)`. There is no
`Ok` or `Err` (checked).

`try expression` inside a function that returns `Result` with the same error type unwraps `Success` or
returns the `Error`, running the function's registered cleanups. To translate an error type, `match` and
construct the new variant. A `try` in an argument list after an owner has already been moved into the
call is rejected: do the fallible step first. (Chapter 6; `try` checked in `examples/basics`.)

## Borrowing and slices

- `&values` lends a read-only view, `&mutable values` an exclusive writable one. Parameters are
  `&Slice<T>` and `&mutable Slice<T>`.
- `&values[start..end]` is half-open and needs `start <= end <= values.len`; outside that it traps, or
  under `terminates` fails to prove.
- One call may take two mutable views of the same array only when the ranges are provably disjoint:
  `f(&mutable v[0..2], &mutable v[2..4])` is accepted and `0..3` with `2..4` is `source.loan-conflict`
  (checked).
- A view is temporary. Binding one to a local (`let rest = &input[a..b]`) is rejected (checked); pass
  the borrow expression directly at each call, or return an index or a `record` of offsets and let the
  caller borrow from its own storage.
- An application function may return a view derived from a parameter with
  `-> &Slice<UInt8> borrows input` (documented).
- `&record.field` and `&mutable record.field` lend one field; sibling fields stay usable.

(Chapter 5.)

## Ownership, moves, and defer

Scalars and plain records copy. `ByteRegion`, `Storage<T>`, files, sockets, tasks, and any record or
enum containing one are owners: passing one by value moves it, and every path out of a function must
release or transfer it. Dropping one is rejected with "owned resource must be released or transferred
before it is discarded" (checked). Using it after a move is rejected with "value or field may be
uninitialized after a move" (checked).

`defer release(owner)` registers a cleanup for a named local owner. Cleanups run in reverse order at
scope exit on normal completion, `return`, and an error propagated by `try`; they do not run on a trap.
After `defer`, the owner can still be borrowed but not moved or closed again. Postconditions observe the
state after cleanups. Matching a move-only enum consumes it; name a resource payload so the arm can
release it. (Chapters 5 and 6.)

## Effects

`effects { ... }` lists what a function may touch. Missing one is `source.undeclared-effect` at the
offending expression (checked).

| Effect | Permits |
| --- | --- |
| `read(parameter)` | Reading through a borrowed parameter, including passing it to a callee that reads it. |
| `write(parameter)` | Writing through a mutable borrow. Reading and writing the same borrow needs both. |
| `host_io` | Calling the host through a library contract (files, sockets, clocks, memory). |
| `read_stdin`, `write_stdout`, `write_stderr` | The byte built-ins `read_byte`, `write_byte`, `write_error_byte`. |
| `preserves_stdout` | A checked promise that nothing reachable writes standard output. |

A function that only uses its own locals and scalar parameters needs no effects clause. A caller's
effects must cover its callees' effects on the same parameters. `effects {}` is a valid explicit empty
list (checked). Host calls are declared inside a provider as
`external function name(...) -> T effects { host_io, ... } = "symbol";`. (Chapter 8.)

## Contracts, providers, and imports

Three kinds of package, each a directory with its own `package.truss`:

```truss
// Contract package: signatures and promises, no bodies.
contract Store {
    function replace(words: &mutable Slice<UInt64>, place: UInt64, other: UInt64, value: UInt64) -> UInt64
        requires place < other and other < words.len
        ensures result == old(words[place])
            and snapshot(words) == update(old(snapshot(words)), other, value)
        terminates
        effects { read(words), write(words) }
}

// Provider package: bodies only. Effects and proof clauses are inherited from the contract.
implementation InlineStore of Store {
    function replace(words: &mutable Slice<UInt64>, place: UInt64, other: UInt64, value: UInt64) -> UInt64 {
        let previous = words[place]
        words[other] = value
        previous
    }
}

// Application: opts in per function and calls through the alias.
function main() -> UInt8 imports Words = Store {
    let mutable words: [UInt64; 2] = [3, 7]
    let previous = Words.replace(&mutable words, 0, 1, 11)
    if previous == 3 and words[1] == 11 { 0 } else { 1 }
}
```

This is `programs/checked-store/`, the smallest complete contract, provider, and application in the
upstream tree. Where each kind of declaration goes (checked):

| Place | Accepts | Rejects |
| --- | --- | --- |
| Top level of the contract's file | `const`, `record`, `enum`, the `contract` block | |
| Inside `contract { }` | `function` signatures, `opaque resource type Name`, `enum`, `model` definitions (documented) | `record`, `const`: "invalid function declaration" |
| Inside `implementation { }` | `const`, `private function`, `private record`, `representation Name { fields }`, `external function` | `enum`, `private enum`, `record` without `private` |
| Top level of the provider's file | the `implementation` block | anything else is not visible inside the block |

A provider sees the contract file's records, enums, and constants by their bare names. A consumer
writes a record through its alias (`K.Pair { low: 1, high: 2 }`), writes enum variants bare
(`K.turn(Left)`, `Left => ...`), and cannot reach the constants. `examples/provider/` is a small
contract and provider in this layout.

A function that names `Alias.Type` in its signature needs the `imports Alias = Contract` clause even if
its body never calls the contract; without it the signature is rejected with "invalid package binding
or provider signature" (checked). (Chapters 7 and 9.)

## Generics and storage

`record Pair<First, Second> { ... }`, `function choose<Value>(...)`, called as `choose<UInt16>(...)`.
Bounds: `<Value: Integer>` (all fixed-width integers), `<Value: UnsignedInteger>`, `<Key: Equatable>`
(integers, `Bool`, payload-free enums).

`Storage<Element>` holds a runtime-sized, partly initialized buffer: `capacity` slots, `len` live
elements. `allocate<Element>(capacity)` returns the storage or an `AllocationError`. Then
`initialize_next`, `try_initialize_next` (returns the value when full), `pop_initialized`,
`transfer_initialized`, `release_storage`, `release_empty_storage`. For most needs prefer the library
collections (`truss/collections/vec`, `map`, `deque`, ...). (Chapter 11.)

## Concurrency

`spawn(worker, value)` moves one transferable value into a named function that has `terminates`, no
preconditions, and no process-wide effects; it returns `Success(task)` or `Error(original)`. `join(task)`
consumes the handle on every path. `parallel_each` lends disjoint slices. `channel<E>(capacity)` gives a
bounded sender and receiver (`try_send`, `try_receive`, `close_sender`, `try_close_receiver`).
`mutex(initial, invariant)` guards a small record with a checked predicate (`try_update_mutex`,
`snapshot_mutex`). Read chapter 16 and the upstream `programs/parallel-pipeline/` before using any of
these; none of it was exercised for this skill.

## Reserved words

Do not use these as identifiers. `from` in particular is tempting as a parameter name and is rejected
(checked).

- Manifests: `package requires from version bind to provider source git subdir variant path`
- Declarations: `contract implementation of record enum opaque owned resource type representation layout`
- Functions: `function external imports effects private`
- Bindings and control: `const let mutable if else match while return try defer`
- Proofs: `model predicate lemma requires ensures terminates invariant decreases proof assert apply`

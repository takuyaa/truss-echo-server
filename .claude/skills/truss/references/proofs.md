# Contracts and proofs

How to state promises and get the checker to accept them. Runnable versions of the patterns below are in
[../examples/proofs/main.truss](../examples/proofs/main.truss) (checked). The full treatment is chapters
9 and 10 of the manual; the last section here indexes chapter 10 by topic.

## Contents

- What the checker knows at each point
- The clauses
- Proof terms: what a clause may say
- Loops
- Diagnostics for failed obligations
- Techniques that make obligations provable
- Bounded quantifiers
- Bytes and sequences
- Model definitions
- Provider proofs and `package.proof`: trap freedom, establishing `ensures`, what publication cannot
  record, both compilers must accept the proof, declarations in a provider, reducing a provider failure
- Chapter 10 by topic

## What the checker knows at each point

The checker reasons about one function at a time. Inside a function it knows:

- the function's own `requires` clauses;
- the conditions of the branches taken to reach the current point, including the two sides of a
  short-circuit `and` / `or`;
- the values it can track through local assignments;
- for each call already made: the callee's `ensures`, and nothing else about the callee;
- for each loop already passed: its `invariant` clauses and the negated loop condition;
- facts established by earlier `proof { assert ... }` blocks.

The usual cause of a failed proof is that a fact the author knows is not in that list. Checked example:

```truss
function half(value: UInt8) -> UInt8 { value / 2 }

function main() -> UInt8 {
    let h = half(10)
    proof { assert h == 5 }        // rejected: proof.assertion, goal "assert h == 5"
    0
}
```

`half` has no `ensures`, so `h` is an arbitrary `UInt8`. The fix belongs in `half`, not in `main`.

## The clauses

| Clause | Who must prove it | Who may use it |
| --- | --- | --- |
| `requires P` | every caller, at the call | the function body, from entry |
| `ensures Q` | the body, at every return | every caller, after the call |
| `terminates` | the body: no trap, and every reachable loop decreases a measure | callers that themselves claim `terminates` |
| `effects { ... }` | the body: it touches nothing else | callers, for borrow and effect checking |
| `invariant I` | the code before the loop, and each iteration | the loop body and the code after the loop |
| `decreases M` | each iteration: `M` stays nonnegative and strictly drops | the termination claim |

Inside `ensures`: `result` is the returned value, `old(expression)` is the value on entry, and a plain
mention of a mutable parameter is its value on return.

`terminates` is the switch between two regimes. Without it, indexes, ranges, subtraction, overflow, and
conversions are checked at run time. With it, each one must be proved impossible to trap, and callees
must have their own termination claims. A provider that implements a contract operation declared
`terminates` is always in the strict regime.

Choose which bad inputs a `requires` rules out and which an `ensures` describes as an ordinary result.
Code at an input boundary (parsing bytes from a socket) should accept everything and describe the error;
an internal helper can require what its callers already know.

## Proof terms: what a clause may say

Clauses are written in a restricted language, not in general Truss expressions.

- Integer comparisons over sums, differences, and multiples by constants (affine arithmetic), joined
  with `and`; Boolean literals. A simple `or` of two comparisons in an `ensures` also checked, but the
  manual states claims as conjunctions and guarded cases, so prefer the `if` form below when a
  disjunction will not prove.
- `to_natural(x)` reads a machine integer as an unbounded natural, so sums cannot overflow inside the
  proof: `to_natural(a) + to_natural(b) == to_natural(old(c))`.
- A claim by cases is `if condition { claim } else { other_claim }`, and the condition may be a `Bool`
  local. With `else { true }` it is how to write "implies" (both checked).
- `match result { Success(v) => claim, Error(_) => claim }` states a claim per variant, naming the
  payload. Every variant needs an arm; use `true` or `false` for an arm with nothing to say or that
  cannot happen.
- Reads of initialized elements such as `input[at]` and `rows[i].key`, each with its index in bounds.
- The predicates below: `forall`, `exists`, `same_bytes`, `snapshot`, and others.

Division is not a proof term. `ensures result == value / 2` is rejected with "malformed or unsupported
proof expression" (checked). State the same fact with multiplication:
`ensures to_natural(result) * 2 <= to_natural(value)` (checked). A call to an ordinary function is not a
proof term either: `ensures result == twice(twice(value))` gets the same message (checked).

## Loops

The checker does not look inside a loop from outside it. Whatever must be true afterwards has to be an
invariant.

```truss
let mutable at: UnsignedWord = 0
while at < input.len
    invariant at <= input.len
    invariant forall(i, at, input[i] != key)
    decreases to_natural(input.len) - to_natural(at)
{
    if input[at] == key { return Some(at) }
    at = at + 1
}
```

Three questions per invariant, in the order the checker asks them:

1. Does it hold before the first iteration? (`at == 0`: the range is empty.)
2. Assuming it and the loop condition, does it hold again after one iteration?
3. With the negated condition, do the invariants give what the code after the loop needs?
   (`at <= input.len` and `at >= input.len` give `at == input.len`.)

Almost every counting loop needs the bound invariant `at <= limit`, because the negated condition alone
gives only `at >= limit`. The measure for an upward count is `to_natural(limit) - to_natural(at)`.

Put each invariant on its own line. The checker reports the first clause it cannot establish, so separate
lines turn "the invariant failed" into "this fact failed".

## Diagnostics for failed obligations

All of these were produced with the compiler named in `SKILL.md`. Run the check with `--diagnostic-format=json` to
get the `code`, the failed clause in `goal`, and a second location in `related`.

| Code | Text | Meaning and usual fix |
| --- | --- | --- |
| `proof.assertion` | failed to prove this assertion | The asserted fact is not known here. Find where it was last known; usually a callee needs an `ensures`. |
| `proof.call-precondition` | call precondition is not established | `primary` is the call, `related` and `goal` the `requires` clause. Add a guard before the call, or a `requires` to the caller. `goal_evaluation: "reduced-false"` means the arguments make the clause false outright. |
| `proof.postcondition` | postcondition is not established on every return | `primary` and `goal` are the failed `ensures`: a single conjunct when the checker can isolate one, the whole clause for a `match`-shaped one. `related` is the exit that does not satisfy it: an explicit `return`, or the function's closing brace when the value is the last expression. Check early returns first. |
| `proof.loop-invariant-entry` | loop invariant is not established at entry | The state before the loop does not satisfy the clause. Fix the initial values or weaken the clause to what is true at entry. |
| `proof.loop-invariant-back` | loop invariant is not preserved | One iteration breaks the clause, or the clause is too weak to prove itself. Add the missing companion invariant. |
| `proof.loop-measure-missing` | terminating function needs a decreases clause on reachable loops | Add `decreases`. |
| `proof.loop-measure-not-decreasing` | loop decreases measure does not strictly decrease | The measure grows or stays equal on some path. |
| `proof.unestablished` | failed to establish a proof obligation | Reported at the function name with no `goal`. Under `terminates`, some index, range, subtraction, multiplication, or conversion in the body can trap, or the body calls a function that does not itself claim `terminates`. Check the callees first, then bisect with `proof { assert ... }` on each bound. |

Other messages without a stable code in this build: "source verification exhausted its proof-search
budget" (split the function; [pitfalls.md](pitfalls.md) has the reduced case) and "malformed or
unsupported proof expression" (the clause uses a form outside the proof language).

## Techniques that make obligations provable

- **Guard before subtracting.** `if used > capacity { return 0 }` then `capacity - used` (checked).
  For a window: `if at > work.len or work.len - at < 8 { return 0 }`; the `or` short-circuits, so the
  subtraction is reached only when it is safe.
- **Widen before multiplying.** `UInt16(width) * UInt16(height)`. For an unsigned product whose bound
  cannot be inferred the checker reports `proof.unestablished` at the expression (documented).
- **Give small helpers exact `ensures`.** A helper that computes an offset should promise the offset,
  as a value (`ensures result == 0 or result == WINDOW_BYTES`) or as a relation to its arguments
  (`difference` in `examples/provider/`). A caller can then prove bounds on what it gets back.
- **Return facts with the value.** `find` in the examples returns `Option<UnsignedWord>` with
  `Some(at) => at < input.len and input[at] == key`. The caller's index is in bounds by contract.
- **Bisect with assertions.** Place `proof { assert bound }` before the failing line and move it upward
  until it passes. The last failing position is where the fact is lost.
- **Split a large function.** Each private function is checked separately against its own contract,
  which bounds the search. This is the remedy for an exhausted proof budget and for a provider function
  that proof publication calls unsupported.
- **Handle rather than prove.** When overflow is a legitimate input condition, use `checked_add` and
  return the error instead of trying to prove it away.

## Bounded quantifiers

`forall(i, end, claim)` says the claim holds for every `0 <= i < end`. It is a fact you can state in an
`ensures` or an `invariant`, and use by instantiating it:

```truss
proof { assert instantiate(i, input.len, input[i] != key, witness) }
```

The binder, bound, and claim repeat the `forall` exactly; the last argument is the index you want the
fact for, which must be provably in range. After the assertion, `input[witness] != key` is known
(checked in `absent_at`).

**What the claim may be.** For a claim about elements, the supported shape is one element (or one
integer field of a record element) at the bound index, compared with a value that does not depend on the
index, or with the index itself: `forall(i, at, input[i] != key)`. Other shapes can parse and then fail
to carry across a loop. A claim guarded by the index, `forall(i, len, if i > last { ... } else { true })`,
was rejected with `proof.loop-invariant-back` (checked).

**A window that does not start at zero** is written with an offset, not a guard:
`forall(j, count, values[start + j] != key)` covers `values[start .. start + count]`. The offset must
not depend on the binder. `instantiate` takes a witness relative to the window start, so the fact about
absolute index `probe` is `instantiate(j, count, values[start + j] != key, probe - start)`. Use this for
any "after", "between", or "suffix" property. Subtraction in the bound (`input.len - at - 1`) needs no
`to_natural` when the surrounding facts show it cannot underflow (checked in `last_index` and
`differs_after_last`).

Documented and not exercised here:

- `exists(i, end, claim, witness)` in an `ensures` names a returned index and what a caller can read
  there: `Some(found) => exists(i, source.len, source[i] == key, found)`.
- The three-argument `exists(i, end, claim)`, with `witness(...)` to prove it and `eliminate(...)` to
  use it, and `prove_forall(i, end, claim, hint)` to establish a universal from an arbitrary index. The
  manual gives one-line descriptions under "Use two quantified indices" and no complete example, so
  expect to experiment with `try-snippet.sh`.

## Bytes and sequences

- `same_bytes(a, a_start, b, b_start, count)`: two byte windows agree. As a `requires` it obliges the
  caller to prove both bounds and the equality; as an `ensures` it gives both (checked in `copy_prefix`,
  with `old(input)` naming the entry contents).
- `snapshot(view)` is the contents of a view as an immutable proof sequence `Seq<T>`;
  `update(sequence, index, value)` is that sequence with one element replaced. Together they state "only
  this element changed": `snapshot(words) == update(old(snapshot(words)), index, value)` (documented;
  this is the upstream `checked-store` contract). Also `slice`, `concat`, `empty<T>()`, `singleton<T>()`.
- `unchanged`, `same_elements`, `same_elements_except(entries, index)`, `mapped_elements`,
  `byte_pattern_absent`, and `computed_bytes` cover storage preservation, pointwise transforms, and
  parser-style claims (documented; see the chapter index below).

## Model definitions

A contract can export proof-only definitions that erase from the executable (documented):

- `model predicate name(parameters) { claim }` names a reusable claim.
- `model function name(parameters) -> Integer { expression }` names a mathematical value; with
  `decreases` it may recurse, and `unfold(call)` in a proof exposes one layer.
- `model lemma name(parameters) { requires ... ensures ... proof { assert ... } }` proves a fact once;
  `apply Alias.name(arguments)` in a proof block uses it.

Reach for these when the same claim appears in several contracts or a property needs induction. The
standard library's sort, map, and SHA-256 contracts are the worked examples.

## Provider proofs and `package.proof`

A package that holds an `implementation` is held to more than an application is. `truss check` on it
already runs the publication checks, and `truss proof update` writes their evidence to `package.proof`.
Everything in this section is checked except the one entry marked observed: each rule was reduced to
a contract and provider of a few lines with `scripts/try-provider.sh`. `examples/provider/` is a provider that passes, with the accepted form
of each rule side by side.

### Every function is proved free of traps

In an application, `function gap(a: UnsignedWord, b: UnsignedWord) -> UnsignedWord { a - b }` checks
and traps at run time. The same body in an implementation is rejected, with or without `terminates`:

```text
truss: provider.truss:2:14: could not derive a required package.proof witness
  gap
```

The JSON form has code `source.209` and the function name as `goal`; it does not say which operation
could trap. Private functions count, and so do private functions nothing calls. What makes it pass:

- a guard in the function: `if a < b { 0 } else { a - b }`;
- a `requires` on a private helper (`requires b <= a`), proved at each call;
- a loop invariant that bounds the index and the counter, as in `count_spaces` in the example.

### A contract `ensures` must be established by the body

The same message names an operation whose postcondition does not follow. A call to a private function
contributes only that function's `ensures`, so a helper with none leaves the operation unproved. Two
forms pass:

```truss
// 1. The helper states the fact exactly, and the operation returns its result.
private function difference(end: UnsignedWord, start: UnsignedWord) -> UnsignedWord
    requires start <= end
    ensures to_natural(result) + to_natural(start) == to_natural(end)
{
    end - start
}

// 2. The helper promises nothing, and the operation re-checks at run time.
function spaces(input: &Slice<UInt8>, limit: UnsignedWord) -> UnsignedWord {
    let count = count_spaces(input)
    if count <= limit { count } else { limit }
}
```

The second form is a choice, not a requirement: it trades a proof about a long function for a
comparison. Use it when the helper is hard to specify and the contract only needs a bound or a case
split. For an operation that returns an enum, the re-check is a `match` on the helper's result that
returns each variant again and guards the one the contract constrains.

### What publication cannot record

```text
truss: provider.truss:52:14: package.proof does not support these declarations yet
  open
```

Code `source.206`, exit status 4. The reduced causes:

- **A `wrapping_*` operation** (`wrapping_add`, `wrapping_subtract`) anywhere in an implementation,
  including a private function nothing calls. Write the arithmetic with a guard instead.
- **A constructor that stores another contract's resource**, such as
  `representation Handle { reactor: TcpReactor.Reactor, turn: UInt8 }`, in two shapes:
  - the record is built in a private function and the operation returns that call;
  - the operation takes a record parameter (`address: Address`) and one of the fields comes from an
    `if` or from a private call. With scalar parameters only, both are accepted.

  The form both compilers accept is one private function that returns the nested resource, called in
  the literal, with scalar parameters on the operation:

  ```truss
  private function bound(port: UInt16) -> R.Reactor imports R = TcpReactor effects { host_io } {
      R.listen_ipv4(R.ReactorAddress { first: 127, second: 0, third: 0, fourth: 1 }, port)
  }

  function open(port: UInt16, seed: UInt8) -> Handle { Handle { reactor: bound(port), turn: seed } }
  ```

  The return type uses the import alias (`R.Reactor`); `TcpReactor.Reactor` beside `imports R =` is
  "invalid package binding or provider signature". Writing the import call in the literal, or binding
  it to a local first, passes `truss` and fails the bootstrap replay (next section) unless another
  field happens to hold an `if` or a private call; do not rely on that. A record
  parameter does not change this: `function open(place: Place) -> Handle` with
  `Handle { reactor: R.listen_ipv4(R.ReactorAddress { ... }, place.port) }` passes `truss` and fails
  the replay with "stale or malformed evidence for open". A constructor of scalar fields with no
  imported resource has none of these limits: it may branch, call private functions, and loop.
- **An operation that borrows such a resource with `&`** and does anything but forward to one
  operation of the nested resource: `X.peek(&outer.inner) > 3`, two calls, or not using the parameter
  at all. `function peek(outer: &Outer) -> UInt8 imports X = L { X.peek(&outer.inner) }` passes. So does
  each rejected body once the parameter is `&mutable Outer` with `read` and `write` effects. A
  resource of scalar fields is not limited.
- **Growing a representation** can move an unrelated function over the same limit (observed, not
  reduced): in a representation that held a nested resource and five scalar fields, adding a sixth
  field made publication reject a private function that only borrowed the resource. Holding the
  nested resource alone and keeping the other state in caller-supplied bytes avoided it.

- **A function that grows** can cross the same limit on its own (observed three times, not reduced). A
  `terminates` function of straight-line arithmetic with about fifteen locals was rejected, and the
  same statements in two functions, one returning a record to the other, were accepted. A private
  function with six parameters, four of them slices, was rejected once two word parameters were added,
  and accepted as a second function with seven parameters and one slice fewer. A function of about
  thirty lines was rejected once one call in it took a record of thirteen fields by value, and accepted
  with its second half moved to a function of its own. An early `return` that makes
  the rest unreachable also makes the message go away, so it is no use for finding the statement at
  fault. Split the function.

The same message with no function named, and exit status 1, has a different cause: the contract
declares an `opaque resource type` and its own package has no `package.proof` yet. Run
`truss proof update` on the contract's package first. `scripts/try-provider.sh` does.

### Both compilers must accept the proof

This section matters only for a provider that a native build will use. `truss build-native` replays a
provider's `package.proof` with `truss-bootstrap`, so there the evidence `truss proof update` writes
has to pass `truss-bootstrap proof check <provider>` as well. `truss check`, `truss build`, and
`truss test` never run that replay. For some bodies the two compilers derive different evidence, and
the replay fails:

```text
truss: package.proof: stale or malformed evidence for open
```

The function named is the one to change. The replay stops at the first such function, so fix it,
run `truss proof update`, and replay again. The shapes found so far, all in functions with no
`ensures` (checked with both compilers; the cause inside the compilers is not known, so treat the
list as incomplete):

| Fails the bootstrap replay | Passes both |
| --- | --- |
| Returning a zero-argument import call: `{ X.secure() }`, in an operation or a private function, also as `if X.secure() { return true } false` | An `ensures` on the function, a tautology if nothing else holds: `ensures result or result == false` |
| Reading a field of a by-value record parameter: `pair.low` as the result, in a condition, bound to a local, or passed to a helper. Also a field of a lower contract's record held in a local, as the result: `let found = token(index, generation)` then `found.generation` | An `ensures` on the function; `terminates` on the contract operation; a conversion `UInt8(pair.low)`; arithmetic on the field; taking `pair: &Pair` |
| A private function that returns a lower contract's record. A plain literal is enough (`R.ReactorToken { slot: 1, generation: generation }`); so is an `if` in a field, an `if` bound to a local first, an `if` between two literals, and `if flag { X.limits() } else { X.Limits { ... } }` | An `ensures` on it (`ensures result.generation == generation`, or `ensures result.low == result.low` when nothing else holds); for the last shape, the same `if` written in the operation |
| A constructor with the import call in the literal or bound to a local | One private function that returns the nested resource (previous section) |

A tail call to an import operation that takes arguments passes both: `X.poke(&mutable outer.inner,
value)`, `R.local_port(&handle.reactor)`, `R.close(handle.reactor)`. `truss-bootstrap check` does not
detect any of this; only the replay does.

### Declarations in a provider

- Inside `implementation { }`: `const`, `private function`, `private record`,
  `representation Name { ... }`, `external function`. An `enum`, a `private enum`, or a `record`
  without `private` is rejected there with "invalid function declaration".
- A `const`, `function`, `record`, or `enum` at the top level of the provider's file is not visible
  inside the block ("unknown local or function", or "invalid function declaration" when a signature
  names the type). An enum a provider needs has to be declared in the contract's file.
- A `representation` field may be another contract's opaque resource, written with the contract name
  (`TcpReactor.Reactor`). Another contract's enum or record is rejected there, and so is a consumer's
  `record Wrap { pair: C.Pair }` (`source.16`). Copy the scalar fields.
- A record or representation is limited to 15 words; the counting rules are in
  [pitfalls.md](pitfalls.md) under "Limits".

### Reducing a provider failure

`scripts/try-snippet.sh` checks an application, which never reaches these rules. Use

```sh
sh scripts/try-provider.sh CONTRACT.truss PROVIDER.truss [check|json] [REQUIRES]
```

It publishes the contract, then checks and publishes the provider, prints what
`truss proof inspect` covers, and replays the evidence with `truss-bootstrap`. A pass ends with
`publish: ok (truss and truss-bootstrap)`. `REQUIRES` is a file of extra manifest lines when the
provider imports a standard-library contract. Start from `examples/provider/` and cut it down to the
function that fails. When the bootstrap replay is the question, give the operation that calls the
function under test an `ensures` in the contract (`ensures result or result == false`), or the
replay stops at that operation first and never reaches the function.

After changing a real contract or provider, republish the proofs in dependency order; the order is in
[packages-and-toolchain.md](packages-and-toolchain.md) under "Locks, and when one goes stale".
`truss proof inspect <package>` lists the declarations the evidence covers.

## Chapter 10 by topic

`docs/language/10-proving-a-contract.md` in the upstream repository is about a thousand lines. Search for the
heading rather than reading it whole.

| Problem | Heading |
| --- | --- |
| First loop proof, end to end | Prove a prefix copy |
| Reading a failure | Read a failed obligation |
| Using a `forall` | Instantiate a bounded claim; Use two quantified indices |
| What a `forall` over elements may say; windows with an offset or stride | Read bounded sequence windows |
| Naming a returned index with `exists` | Give an index as a witness |
| Claims per enum variant | Match a tagged payload |
| Bytes copied or preserved | Compare byte windows; Preserve initialized ranges |
| "Only this element changed" | Compare immutable sequences |
| Element-wise transforms | Prove a pointwise transform |
| Records in slices | Relate record views |
| Reusable definitions | Name a public model predicate; Define an integer model function; Apply a public model lemma |
| Induction | Unfold a ranked model function; Prove a lemma by decreasing rank |
| Sorting and permutations | Order adjacent elements and byte keys; Prove that exchanges preserve elements |
| Parsers | Exclude byte patterns; Prove equal parser results from equal byte views; Check a radix fold over written bytes |
| Hashes and bit operations | Compare unsigned bit operations; Check an FNV-1a fingerprint over a byte window |
| Bytes produced by another operation | Bind a byte window to a producer; Relate block histories |

# MoonBit Base Conventions

Use this reference when writing or reviewing MoonBit. Verification scope and command policy are defined in [the project guide](../CLAUDE.md#commands-and-verification); this document adds MoonBit-specific syntax and tooling cautions.

## Quick Reference

| When...                    | Use...                              | Not...                        |
|----------------------------|-------------------------------------|-------------------------------|
| Top-level fixed value      | `const`                             | `let`                         |
| Local immutable binding    | `let`                               | `const` (illegal in functions)|
| Mutable variable           | `let mut`                           |                               |
| Bail out early             | `guard`                             | `if ... { return }`           |
| Branch on variants         | `match`                             | chained `if/else`             |
| Option/Result inspection   | `match` or `x is Some(v)`           | `is_some()`/`is_none()` + unwrap |
| Filter/map a collection (cold path) | `Iter` chain or `[ for x in xs if cond => f(x) ]` | `let mut out = []` + push loop |
| First/last/shape of array  | view patterns `[head, ..tail]`      | `.length()` checks + indexing |
| String prefix/suffix/shape | `s[:]` + pattern match              | converting to `Array[Char]`   |
| Simple boolean             | `if/else`                           |                               |
| Constrained values         | checked constructor, restricted construction | repeated checks at use sites |
| Empty callback body        | `() => ()`                          | `() => {}` (map literal!)     |
| Tuple field access         | `.0`                                | `._` (deprecated)             |
| Fallible return type       | `T raise SpecificError`             | `try?` (removed)              |
| Iteration                  | `for .. in`                         | `loop` (deprecated)           |
| Type visibility            | expose only the operations callers need | `pub(all)` for convenience |
| Re-export from dependency    | `pub using @pkg { type T }`       | manual wrapper functions      |
| Foreign trait + foreign type | newtype wrapper                   | direct impl (orphan rule)     |
| Unimplemented placeholder  | `...`                               | leaving in committed code     |
| Debugging derive           | `derive(Debug)` + manual `impl Show` for `inspect` | `derive(Show)` warns [0027] |
| Regex matching             | `s =~ re"pattern"`                  | `lexmatch`/`lexmatch?` (deprecated) |
| Reduce nesting in DSLs     | `<\|` reverse pipeline              | deeply nested parentheses     |

## MoonBit Code Search

Prefer `moon ide` over grep/glob for MoonBit-specific code search. These commands use compiler semantics instead of text matching.

```bash
moon ide peek-def SampleStore::commit     # Go-to-definition with context
moon ide peek-def --loc dsp/sample_player.mbt:5:12  # File:line:column
moon ide find-references SampleStore::commit   # All usages across codebase
moon ide outline player/                  # Package structure overview
moon ide doc "String::*rev*"              # API discovery with wildcards
```

Common symbol forms:

```text
Symbol
@pkg.Symbol
Type::method
@pkg.Type::method
```

When to use: finding definitions, tracing usages, understanding package APIs, discovering methods. Falls back to grep only for non-MoonBit files or cross-language patterns.

### Convention Audit Commands

`moon ide` audits **semantic** properties (symbols, types, visibility). Grep audits **stylistic** choices (which keyword was used). Both are needed.

```bash
# Semantic audits (moon ide)
moon ide analyze <pkg> | grep "can be removed"       # Over-exposed pub(all)
moon ide analyze <pkg> | grep "usage: 0"             # Unused public APIs
moon ide outline <pkg> | grep ' | let '              # Top-level let → review if should be const
moon ide outline <pkg> | grep 'const'                # Verify const usage exists
moon ide find-references abort --loc <file:line>      # abort sites → potential guard candidates
moon ide doc --dump /tmp/symbols.jsonl                # Full symbol dump (NEVER pass a source file path — it overwrites!)

# Stylistic audits (grep — moon ide can't see keywords like return/if/guard)
grep -rn 'if .* { return' <pkg>/*.mbt                # guard candidates (early return)
grep -rn '() => {}' <pkg>/*.mbt                      # Empty callback anti-pattern
```

## Bindings & Visibility

- **`const`** for top-level compile-time constants. It is valid only at top level; functions use `let` for immutable local bindings. For a fixed value at module scope (magic numbers, sizes, thresholds, string keys), always use `const`.
  ```moonbit
  const MAX_SIZE = 1024      // correct — top-level fixed value → const
  const PREFIX = "incr"      // correct — top-level fixed string → const
  //! let MAX_SIZE = 1024    // wrong — use const for top-level fixed values

  fn main {
    let x = 10               // correct — immutable local binding
    let mut i = 10            // correct — mutable local binding
    //! const LOCAL = 10      // ILLEGAL — const cannot appear inside functions
  }
  ```
- **Visibility:** Functions and top-level bindings are package-local unless marked `pub`. For types, visibility controls what callers can do with a value. Re-exporting a name is a separate decision.

  | Struct or enum declaration | What another package can do |
  |---|---|
  | `priv struct T` | Cannot name `T`. Use for implementation details. |
  | `struct T` | Name and pass `T`, using only its exported operations. The representation is abstract. |
  | `pub struct T` | Also read visible fields or match variants. Cannot construct or update the representation directly. |
  | `pub(all) struct T` | Also construct and update accessible fields where permitted. Use when callers may choose the representation's values. |

  `priv` hides individual fields. A public constructor can still return a read-only or abstract value. When every field is private, write `struct T`. An immutable type that hides nothing is a record: make its fields readable instead of adding accessors, as [MidiNote](../pitch/midi_note.mbt) does. Keep methods on a type that hides part of its state or changes it, as [Clock](../transport/clock.mbt) does. A type that must hide its representation but is stored in another package's `#valtype` cannot be abstract (error 4173): keep `pub struct` with `priv` fields and `#warnings("-pub_struct_all_private")`, as [ControlValue](../control/value/value.mbt) does. For traits, `pub trait` lets consumers call methods but keeps implementations in the defining package; `pub(open) trait` lets other packages implement it. See [MoonBit access control](https://docs.moonbitlang.com/en/stable/language/packages.html#access-control).
- **Constructor aliases:** `using @pkg { type T }` imports a constructor alias so `T(args)` works instead of `@pkg.T(args)`. `#alias(Name)` on a type definition creates a local alias. Both work with tuple structs, structs with custom constructors, and single-constructor errors.
  ```moonbit
  using @ref { type Ref }
  let r = Ref(42)             // instead of @ref.Ref(42)
  ```
- **Re-exports with `pub using`:** `pub using @pkg { type T, trait Trait, fn_name }` both re-exports symbols to consumers AND makes them available locally without prefix. Use this for facade packages that provide backward compatibility during package splits.
  ```moonbit
  // In facade package — re-exports all DSP types from @dsp
  pub using @dsp {
    type AudioBuffer,
    type DspContext,
    type Waveform,
    trait ArithSym,
    is_finite,
  }
  // Consumers of this package see AudioBuffer as if defined here.
  // Code within this package can use AudioBuffer without @dsp. prefix.
  ```
  **What works through `pub using`:** function calls, type annotations, method calls on re-exported types, trait bounds, enum pattern matching via `Type::Constructor`.

  **Enum constructor caveat:** bare enum constructors via `@pkg.Constructor` need a normal `using` import and type-qualified constructor form:

  ```moonbit
  using @pkg { type T }
  T::Constructor(args)
  ```

  This is standard MoonBit, not a `pub using` limitation. The `.mbti` interface shows re-exported types with their canonical origin (e.g., `@dsp.AudioBuffer`), but consumer code using the facade path still compiles.
- **Naming:** `snake_case` for functions, methods, variables, and modules. `PascalCase` for types, enums, and constructors. `SCREAMING_SNAKE_CASE` for `const` constants.

## Types and package boundaries

Start with the invalid operation you want to rule out. Keep the rule in the smallest existing package that has the facts to enforce it. A new file can separate code; a new package should change who can construct a value, which dependencies are allowed, or which callers can reuse the code. Check `moon.pkg`, the generated `.mbti`, and [the architecture checks](../scripts/check-architecture-boundaries.sh). An `internal/` package restricts imports to its parent subtree.

- **Distinguish units only where confusion matters.** `type T = Int32` is an alias. `pub struct T(Int32)` is a distinct, read-only tuple struct. The single-field tuple wrapper is unboxed; adding `#valtype` to it is an error (4173). The wrapped value may itself allocate. For a small immutable record, see [SampleNumber](../dsp/sample_player.mbt). Verify actual render-path allocations on the target.
- **Separate choices from data.** Use a closed enum when each case needs different behavior. Use records for entries that differ only in data. Match the cases explicitly when adding a case should force a review of every handler.
- **Keep mutable storage private.** A read-only field of type `FixedArray[Float]` still exposes a writable array. An abstract owner can expose `ArrayView[Float]` for reads. A view does not freeze other aliases or make a snapshot. Specify when the owner may overwrite the buffer; copy only where a longer lifetime requires it, outside rendering. FFI `#borrow` and `#owned` describe reference counting, not exclusive access in MoonBit.
- **Bind operations to their owner.** A phantom parameter distinguishes `Slot[A]` from `Slot[B]`, but two stores of type `Store[A]` still accept the same slot type. When an operation belongs to one instance, capture that instance as [Cue does for Player](../player/player.mbt). If independent inputs must meet, check compatibility at admission, before rendering.

## Control Flow

- **Decision tree:**
  ```
  Need to bail out early (precondition, unwrap, validation)?
    ├── yes → guard (bool or pattern — keeps happy path unindented)
    └── no → Destructuring enum/Option/Result variants?
          ├── yes → match (exhaustive, compiler-checked)
          └── no → if/else (simple boolean)
  ```
  **`guard`** filters out the bad case so the rest of the function stays flat. Prefer `guard` over `if ... { return }` or nested `match` when only one branch exits early.
  ```moonbit
  guard opt is Some(x) else { return Err("missing") }
  guard n > 0 else { fail("n must be positive") }
  // happy path continues here — no nesting
  ```
  Note: `guard let Pattern = expr else { ... }` does NOT compile in current MoonBit — it parses as a Unit statement and the binder doesn't escape. Use the `<expr> is <Pattern>` form above.
- **Iteration:** `for .. in` with accumulator state. `loop` keyword is deprecated.
  ```moonbit
  // Preferred: for-in with accumulator
  for x in xs; sum = 0 {
    continue sum + x
  } nobreak { sum }

  // Also fine: for-in with mut for simple cases
  let mut acc = 0
  for i in 0..<n { acc += xs[i] }
  ```
- **Loop expressions:** Prefer them for loops that naturally compute a value: sums, counts, folds, any/all scans, min/max/peak searches, and small tuple accumulators. Do not mechanically rewrite procedural loops; keep parser state machines, buffer-filling loops, hot DSP paths, and side-effect-heavy graph/edit code imperative when that is clearer.
- **Destructuring tuple-element arrays:** `for (a, b) in xs` is a parse error `[3002]` — `for .. in` binds identifiers, not patterns. For an `Array[(A, B)]`, both `for a, b in xs` and `xs.iter2()` yield **(index, element)** (`a : Int`, `b : (A, B)` — `Array::iter2() -> Iter2[Int, A]`), NOT the tuple components. To destructure the components, wrap the iterator in `Iter2` (a newtype over `Iter[(X, Y)]`, in prelude) — its two-binder `for` / `.each` yield `(X, Y)`. Otherwise destructure in the body. Tuple-pattern lambda params (`.each(((a, b)) => ...)`) are also a parse error.
  ```moonbit
  for a, b in Iter2(xs.iter()) { ... }       // a : A, b : B
  for p in xs { let (a, b) = p; ... }         // body destructure
  ```
- **List comprehensions (v0.9.2):** `[ for x in xs => f(x) ]` builds an array; add `if cond` before `=>` to filter. The same `[ for ... => ... ]` shape constructs `Array`, `String`, `Bytes`, or lazy `Iter` based on the target type. Control-flow constructs (`break`, `continue`, etc.) are not currently allowed inside the body.
  ```moonbit
  let doubled : Array[Int] = [ for x in xs => x * 2 ]
  let evens   : Array[Int] = [ for x in xs if x % 2 == 0 => x ]
  let iter    : Iter[Int]  = [ for x in xs => x ]      // typed context selects Iter
  ```
- **Iterator construction from literals (v0.9.2):** An array literal in a context expecting `Iter` becomes an `Iter`, but element expressions are still evaluated eagerly. The spread form `[ a, ..it, b ]` is what triggers lazy evaluation of `it`'s side effects.
- **Regex matching:** Use `s =~ re"pattern"` for regex. Patterns compose with `+` (concat), `|` (alternation), `as name` (captures), and `before=`/`after~` (surrounding text bindings).
  ```moonbit
  let s = "==abc=="
  let _ = s =~ re"abc"                                      // simple match
  let _ = s =~ (re"a" + re"bc", )                           // pattern composition
  let _ = s =~ (((re"x" as x) | re"b") + re"bc", before=y, after~) // captures + context
  ```
- **Reverse pipeline `<|`:** Reduces nesting in DSL/view code. `f <| args` is equivalent to `f(args)`. As of v0.9.2, `<|` also supports method-call receivers, threading the right-hand side as the last argument: `obj.method(a, b) <| last_arg` desugars to `obj.method(a, b, last_arg)`.
  ```moonbit
  fn view() -> Html {
    div <| [
      text("hello"),
      ul <| [ li("item 1"), li("item 2") ],
    ]
  }

  // v0.9.2 — method receiver on the LHS of <|
  buf.write_section("body") <| render(children)
  ```
- **StringView/ArrayView patterns:** Use a whole view for prefix/suffix matching. `String::view` is deprecated. Use `exact_view` for checked bounds when slicing a string.
  ```moonbit
  match s[:] {
    [.."let", ..rest] => ...  // prefix match
    [a, ..rest, b] => ...     // first and last
    _ => ...                  // fewer than two characters
  }
  ```

## Functions & Types

- **Arrow functions:** `() => expr` (zero params, single expression), `() => { stmts }` (multi-statement), `x => expr` (one param), `(x, y) => expr` (multiple params). Empty body: `() => ()` — not `() => {}` which MoonBit parses as a map literal. Named functions (`pub fn`, `fn name(...)`) are unaffected.
- **Custom constructors:** Use `Type::Type` when construction enforces a rule or supplies defaults. A constructor alone cannot protect an invariant if callers can bypass it with a literal. For plain internal records, a literal suffices.
  ```moonbit
  pub struct Limit {
    value : Int32
  }

  pub suberror InvalidLimit {
    NonPositive(Int32)
  }

  pub fn Limit::Limit(value : Int32) -> Limit raise InvalidLimit {
    guard value > 0 else { raise NonPositive(value) }
    { value, }
  }
  ```
  Another package, including a black-box test, can call `@pkg.Limit(5)` and read `.value`, but cannot construct `{ value: -1 }` as a `Limit`. Generic constructors put type parameters on the method, e.g. `fn[T] Box::Box(value : T) -> Box[T]`.
- **Trait impl:** `pub impl Trait for Type with method(self) { ... }` — one method per impl block
- **Orphan rule** (error 4061): can't impl foreign trait for foreign type — use a private newtype wrapper
- **Error handling:** Use `T raise E` for a fallible operation with a concrete `suberror E`. Calls propagate errors automatically. Catch only the operation you can handle: catching several error types together widens the binder to `Error`. Use `T?` for ordinary absence and `Result[T, E]` when the outcome itself is data. `try?` was removed; write `try Ok(f(x)) catch { e => Err(e) }` when you need that value. Keep typed causes until the reporting boundary. `abort` cannot be caught.
- **JSON boundaries:** `#derive(FromJson)` checks structure. A string field alone does not establish a valid name or path. Parse constrained values with their existing constructors. In a custom `@json.FromJson` implementation, `raise ctx.error(message)` preserves the field path (e.g. `/samples/1/file`). Use `@json.parse(text, reject_duplicate_keys=true)` when repeated object keys are invalid. Duplicate names across array entries are a separate collection rule. Keep JSON dependencies in the adapter.
- **TODO syntax:** `...` is a placeholder for unimplemented code. It type-checks as any type but aborts at runtime. Do not leave `...` in committed code.
- **Newtype wrappers (v0.9.2):** Use `struct T(Underlying)` for single-field wrappers. The old `type T Underlying` newtype declaration was removed in v0.9.2.
- **Local mutual recursion (v0.9.2):** Local `fn name(...)` bindings no longer form a mutually recursive group implicitly (top-level `fn` declarations are unaffected). Use `letrec name = fn(...) { ... } and name2 = fn(...) { ... }`:
  ```moonbit
  fn outer() -> Bool {
    letrec even = fn(n : Int) -> Bool {
      if n == 0 { true } else { odd(n - 1) }
    }
    and odd = fn(n : Int) -> Bool {
      if n == 0 { false } else { even(n - 1) }
    }
    even(4)
  }
  ```

## Testing

- **Files:** `*_test.mbt` (blackbox), `*_wbtest.mbt` (whitebox), `*_benchmark.mbt`
- **Assertions:** Use `inspect` for snapshots, `@qc` for properties
- **Panic tests:** name starts with `"panic "` — test runner expects `abort()`
- **Blackbox tests** cannot construct internal structs — use whitebox tests or expose constructors
- **Block-style:** Code organized in `///|` separated blocks
- **File-scoped tests:** Pass the positional file path, for example `moon test mini/mini_test.mbt`. The `-f/--filter` option matches test names, not filenames. A filename used as a filter can report `Total tests: 0` with exit 0; that is not successful verification. Check that the intended tests actually ran.
- **Snapshots:** Use `moon test --update` only for intentional behavior changes, and review the updated expectations rather than accepting failures automatically.
- **Proof-enabled packages:** Run `moon prove` when changing `proof_ensure` properties in a package with `proof-enabled: true`.

## Pitfalls

- `._` syntax is deprecated — use `.0` for tuple access
- `ref` and `protected` are reserved keywords — do not use as variable/field/parameter names. `protected` rejection surfaces as Warning [0035].
- `Ref::new(x)` does NOT exist — core/ref exposes `Ref::Ref(x)` and standalone `@ref.new(x)`; idiomatic form is `Ref(x)` (calls the `Ref::Ref` constructor)
- `@hashmap.HashMap::new()` is `#deprecated` — use `@hashmap.HashMap([])` (the `HashMap::HashMap(ArrayView)` constructor with an empty array)
- `() => {}` is a map literal rather than an empty function body; use `() => ()`
- `loop` keyword is deprecated — use `for .. in`
- For cross-target builds, use per-file conditional compilation rather than `supported-targets` in moon.pkg.json
- `derive(Show)` on containers (tuple/array/map/set/Option/Result) is deprecated in v0.9.2 — use `derive(Debug)` for diagnostics and `@debug.assert_eq(...)` for test assertions. `Show::output` is now consistent with `Show::to_string` (both unquoted) for `String`/`Char`
- Local mutually recursive `fn` no longer works — use `letrec`

## Code Changes & Review

- Before suggesting code removal, check if symbols are re-exported as public API for downstream consumers. Do not delete structs/types that appear unused internally but may be part of the library's public interface.
- Never dismiss a review request — always do a thorough line-by-line review even if changes seem minor
- Check for: integer overflow, zero/negative inputs, boundary validation, generation wrap-around
- Do not suggest deleting public API types (Id structs, etc.) as 'unused' — they may be needed by downstream consumers
- Verify method names match actual API before writing tests (e.g., check if it's `insert` vs `add_local_op`)

## Development Workflow

Follow [Commands and verification](../CLAUDE.md#commands-and-verification) for check timing, test scope, formatting, interface updates, and performance evidence. Check coherent changes and fix their failures before building on them; there is no separate per-file check or unconditional full-suite requirement here.

### Workspace Commands

For multi-project workspaces (monorepos with multiple `moon.mod`):
- `moon work init` — Initialize a workspace
- `moon work use <path>` — Add a project to a workspace
- `moon work sync` — Sync dependencies across workspace members

### v0.9.2 Toolchain Updates

- **Per-member preferred-target:** Workspace builds (`moon build`, `moon test`) now respect each member's declared `preferred-target`, so mixed frontend/backend projects can build in a single command.
- **`moon run -c '<script>'`:** Execute a snippet without creating a file. Useful for one-off probes inside a project.
- **Path-based `moon run`:** Execute a project by path without changing directories or passing `--manifest-path`.
- **Native LSP:** `moon lsp` ships an OCaml-based LSP binary. Enable in VS Code with `"moonbit.nativeLsp": true`.
- **`MOON_WORK` env var:** Override the `moon.work` location, or set `MOON_WORK=off` to disable workspace behavior for a single invocation.
- **Manifest migration:** This repository already maintains `moon.mod` by hand. The toolchain rejects `moon.mod.json`; `moon fmt` converts one to `moon.mod`.

### Toolchain 0.10.21 idioms

Since `0.10.21`, `ToJson` lives in `@json`, so primitives have no `.to_json()`
method: write `Json(value)`. Write `Ref(value)`, `n.to_int64()`, and
`n.to_double()` instead of the deprecated `@ref.new`, `Int64::from_int`, and
`Double::from_int`. The packages whose existing `Result`-returning APIs are
deliberate disable `result_error_return` in their own `moon.pkg`.

### Explicit trait methods

MoonBit v0.10.14 warns when trait methods are promoted implicitly. Preserve
an intended method-call API with explicit declarations such as
`pub extend Revision with Eq::{equal, not_equal}` and
`pub extend Revision with Debug::{to_repr}`; the trait implementations remain
the source of behavior. The cookbook parser's identity, pattern, and song
dependencies use this form so its `--deny-warn` check stays strict.
Black-box tests must qualify package calls, for example `@mini.parse_song`.

### Arguments on the render path

How an argument is passed decides whether a call allocates. Checked in the
generated C and WAT with moonc `v1.0.0-rc1` (#612); recheck after a toolchain
upgrade before relying on it.

| Argument | native | wasm-gc |
|---|---|---|
| Plain labelled argument (`decay~ : StageTime`) | by value | by value |
| Optional argument (`x? : T` or `x~ : T = default`, the default computed in the callee, for example from `self`) whose `T` is a one-field `#valtype` over `Int` (other field types untested) | `i64` with a sentinel for `None` | `i64` with a sentinel |
| The same whose `T` wraps a `Float` (`SustainLevel`) | `moonbit_malloc` for `Some` at each call that passes it, unless the wrapper is inlined (below) | `struct.new` for `Some` likewise |
| A `#valtype` struct with several fields, built per call (`{ ..shape, sustain: s }`) | by value | `struct.new` at each construction |

The boxing is decided by the optimizer: when the wrapper that resolves the
optional arguments is inlined into a call site, the `Some` disappears. In a
probe for #615 it disappeared on native and wasm-gc for a small function with
one call site, and in the #612 probe it stayed for one with two, so neither
outcome can be relied on. So a render-path API takes plain labelled
arguments, or one method per setting (`Adsr::set_decay`, #615).
`Adsr::gate_on_with` takes all four stage settings rather than optional ones
defaulting to the present settings, which could box a new sustain level on
every call. The allocation audits follow calls from the callee, so they miss
an `Option` boxed at the call site: check the caller's generated code when
adding an optional argument on the render path.

## Git & PR Workflow

- Always check if git is initialized before running git commands
- After rebase operations, verify files are in the correct directories
- When asked to 'commit remaining files', interpret generously even if phrasing is unclear
- When merging PRs, always verify CI status is passing rather than skipped before proceeding. Never represent CI as green if any checks were skipped or failed.
- After rebasing or refactoring, verify file paths haven't shifted unexpectedly. Run `git diff --stat` to confirm only intended files changed.

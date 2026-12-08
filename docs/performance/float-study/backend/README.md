# Where does Float round to 32 bits? (2026-12-08)

In this version, `Float` is not just 32-bit on store. In `a[i] * gain + bias`, both the product and the sum were rounded. On Native and both Wasm targets, array elements were also 32-bit. On JS, however, the `FixedArray[Float]` literal in this probe became an ordinary array; `Math.fround` determined the precision of the arithmetic. **This is not evidence that changing the type halves buffer size or speeds up processing on every target.**

## Reproduction

Environment: Linux x86-64, moon / moonrun `0.1.20261117 (eb64713)`, moonc `v0.10.21+06da1ed44`, bundled core `0.10.21+06da1ed44`, GCC `14.2.0`, Node `v26.13.1`. Copy the [source](probe.mbt.txt) to a temporary module to isolate it from the main package. The inputs were fixed, but the functions marked `#inline(never)` took the array, index, and coefficients as arguments: the generated expressions were not compile-time constants. Run the following in Bash from the repository root.

```bash
set -eu
s=$(mktemp -d "${TMPDIR:-/tmp}/moondsp-float-backend.XXXXXX")
cp docs/performance/float-study/backend/probe.mbt.txt "$s/probe.mbt"
printf 'name = "local/probe"\nversion = "0.1.0"\n' > "$s/moon.mod"
printf 'import { "moonbitlang/core/math" }\noptions("is-main": true)\n' > "$s/moon.pkg"
NEW_MOON_MOD=0 moon version --all
for t in native wasm wasm-gc js; do
  NEW_MOON_MOD=0 moon -C "$s" run . --release --target "$t" > "$s/$t.out"
  diff -u <(printf 'true\n%.0s' {1..8}) "$s/$t.out"
done
for t in wasm wasm-gc; do
  NEW_MOON_MOD=0 moon -C "$s" build --release --target "$t" --output-wat
done
b="$s/_build"
rg -n 'step32|step64|math32' "$b/native/release/build/probe.c" \
  "$b/js/release/build/probe.js" "$b"/{wasm,wasm-gc}/release/build/probe.wat
NEW_MOON_MOD=0 moon -C "$s" build --release --target native --dry-run | grep 'probe\.c$'
objdump -d "$b/native/release/build/probe.exe" | grep -A12 '<_M0FP25local5probe6step32>:'
```

## Reading the generated code

The excerpts below omit identifiers, bounds checks, and temporary variables from the functions under test. `step32` and `step64` perform the same calculation and write the result back to the array. Allocating the array itself is distinct from boxing an element on the heap each time it is read.

| Target | Arrays and arithmetic | Evidence and limits |
|---|---|---|
| Native C | `float*` and `double*`. `tmp = a[i] * gain; y = tmp + bias; a[i] = y;` | `moonbit_make_float_array_raw(5)` and `moonbit_make_double_array_raw(1)`. In the bundled `lib/runtime/runtime.c`, both call `moonbit_malloc_array(moonbit_BLOCK_KIND_VAL_ARRAY, shift, len)` with a shift of 2 or 3, respectively. Elements are stored directly (4 or 8 bytes each), excluding the object header and other overhead. |
| wasm | `f32.load → f32.mul → f32.add → f32.store`; Double uses the corresponding `f64.*` instructions. | Linear memory addresses are `i32`; the index shifts are 2 and 3, respectively. There are no per-element references or boxes. |
| wasm-gc | `array.get` and `array.set` on `(array (mut f32))` / `(array (mut f64))`. Arithmetic uses `f32.mul/add` / `f64.mul/add`. | The array itself is a GC reference; its elements are numeric values, not references. The total GC object size was not measured. |
| js | `const f = [Math.fround(16777216), ...]` and `const d = [16777216]`. The Float expression is `Math.fround(Math.fround(a[i] * gain) + bias)`; the Double expression is `a[i] * gain + bias`. | JS `Number` values and ordinary arrays. There is no explicit per-element boxing or `Float32Array` construction. This output alone does not establish the engine's internal representation, actual memory use, or the instructions emitted by the JIT. |

## Math functions, FMA, and SIMD

- `math32` deliberately computes `sqrt(Float) → Double → sin(Double) → Float`. Native uses `sqrtf`, a `(double)` cast, libm's `sin`, then a `(float)` cast. Both WAT outputs show `f32.sqrt → f64.promote_f32 → call …sin → f32.demote_f64`. The JS is equivalent to `Math.fround(Math.sin(Math.fround(Math.sqrt(x))))`. Sine is not a single instruction common to all targets.
- In particular, on both Wasm targets the **Double version** of `@math.sin` creates `let y = [0.0, 0.0]` for argument reduction on finite inputs. The generated WAT shows `moonbit.float_array_make_raw` and `moonbit.gc.malloc` on wasm, and `array.new_fixed ... 2` and `struct.new` on wasm-gc. This creates a work array; it does not box the elements. The absence of allocation in `step32` cannot be extrapolated to a whole render path that includes transcendental functions.
- There are also Float-specific functions: `@math.sinf`, `cosf`, `expf`, `lnf`, and `powf`. Unlike the explicit promotion and demotion above, `sinf` has its own implementation (`trig_reduce → sin_cos_core` in `math/trig.mbt`). By contrast, `expf` starts with `x.to_double()`. A public Float signature does not guarantee that all internal operations use f32. This probe did not measure the speed or maximum error of these functions.
- This Native release build compiled the C code with `-O2 -ffp-contract=off`. The machine code for `step32` was `mulss; addss; movss` (scalar), not a fused multiply-add. The WAT also has separate multiply and add instructions, and JS rounds the product first. Neither `fma` nor `mul_add` was found in the installed public `.mbti` files for `math,float,double,builtin`. This does not rule out other compiler settings or FFI options.
- This single-element function contained no instruction that computed multiple lanes at once. `core/v128/README.mbt.md` describes the SIMD API as experimental and omitted from the generated public interface. Changing the type to Float does not by itself demonstrate SIMD use. Loops over real blocks, autovectorization, and the browser JIT's final code were not examined.

## Numerical checks

All four targets printed eight lines of `true`, in the order below. These checks do not compare speed or waveform quality.

| # | Observation |
|---|---|
| 1, 2 | `16777216 + 1` gives `16777216` in Float (the midpoint rounds to even) and `16777217` in Double. |
| 3 | Applying `*1 + 0` to the smallest positive Float subnormal preserves the bit pattern `0x00000001`. It did not flush to zero in this environment. FTZ/DAZ settings on other hosts were not tested. |
| 4 | `(-0) * 1 + (-0)` gives `0x80000000`. The test checks the sign bit rather than relying on numerical equality alone. |
| 5, 6 | Doubling the largest finite Float, `0x7f7fffff`, gives `+∞`; applying `*0 + 0` to that result gives NaN. The test does not compare NaN payloads or signs. |
| 7 | `(1 + 2⁻²³)² − (1 + 2⁻²²)` gives `+0`, distinguishable from the `2⁻⁴⁶` that would remain without rounding the product. |
| 8 | `math32(1)` lies in `(0.84, 0.85)`. Bitwise agreement across math libraries is not required. |

Specification versus implementation: [MoonBit Fundamentals: Number](https://docs.moonbitlang.com/en/latest/language/fundamentals.html#number) specifies that real-number literals default to Double (64 bits) and that Float is 32 bits. The fixed length of FixedArray in [Array](https://docs.moonbitlang.com/en/latest/language/fundamentals.html#array) does not specify its JS storage format. Apart from those type widths, the implementation observations above apply only to the bundled version. The files inspected were `$HOME/.moon/lib/core/{float/methods.mbt,math/moon.pkg,math/trig_double_sincos_native.mbt,math/trig_double_sincos_non_native_or_js.mbt,math/trig_double_js.mbt}` and, for the Native ABI, `$HOME/.moon/include/moonbit.h` and `lib/runtime/runtime.c`.

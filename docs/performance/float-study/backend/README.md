# Float はどこで 32 bit になるか（2026-12-08）

この版の `Float` は単に「格納するときだけ 32 bit」ではない。`a[i] * gain + bias` の積でも和でも丸まった。Native と二つの Wasm ターゲットでは配列要素も 32 bit だが、JS では今回の `FixedArray[Float]` リテラルは通常の配列で、演算側の `Math.fround` が精度を決めていた。**型を変えれば全ターゲットでバッファが半分になる、あるいは処理が速くなる、という証拠ではない。**

## 再現

Linux x86-64、moon / moonrun `0.1.20261117 (eb64713)`、moonc `v0.10.21+06da1ed44`、同梱 core `0.10.21+06da1ed44`、GCC `14.2.0`、Node `v26.13.1`。本体パッケージから切り離すため、[ソース](probe.mbt.txt)を一時モジュールにコピーする。入力は固定したが、`#inline(never)` を付けた関数の引数は配列・添字・係数であり、生成された式はコンパイル済み定数ではない。リポジトリのルートで Bash から実行する。

```bash
set -eu
mkdir -p .amp/in/orb-backup
s=$(mktemp -d .amp/in/orb-backup/backend.XXXXXX)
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

## 生成物の読み方

以下は対象関数から識別子・境界検査・一時変数を省いた抜粋。`step32` と `step64` は同じ計算を行い、配列に書き戻す。配列自体の確保と、各要素を取り出すたびにヒープへ箱詰めすることは別である。

| ターゲット | 配列と算術 | 根拠と限界 |
|---|---|---|
| Native C | `float*` と `double*`。`tmp = a[i] * gain; y = tmp + bias; a[i] = y;` | `moonbit_make_float_array_raw(5)` と `moonbit_make_double_array_raw(1)`。同梱 `lib/runtime/runtime.c` の実体は `moonbit_malloc_array(moonbit_BLOCK_KIND_VAL_ARRAY, 2 または 3, len)`。要素は直接格納（4 / 8 byte）。オブジェクトヘッダ等は別。 |
| wasm | `f32.load → f32.mul → f32.add → f32.store`。Double は対応する `f64.*` | 線形メモリのアドレスは `i32`、添字シフトは 2 / 3。要素ごとの参照や箱はない。 |
| wasm-gc | `(array (mut f32))` / `(array (mut f64))` に `array.get` と `array.set`。算術は `f32.mul/add` / `f64.mul/add` | 配列そのものは GC 参照、要素は数値型であって参照型ではない。GC オブジェクト全体の大きさは測っていない。 |
| js | `const f = [Math.fround(16777216), ...]`、`const d = [16777216]`。Float の式は `Math.fround(Math.fround(a[i] * gain) + bias)`、Double は `a[i] * gain + bias` | JS の `Number` と通常の配列。要素ごとの明示的な箱生成も `Float32Array` 構築もない。この出力だけではエンジンの内部表現・実メモリ量・JIT 後の命令は決まらない。 |

## 数学関数・FMA・SIMD

- `math32` は意図して `sqrt(Float) → Double → sin(Double) → Float` とした。Native は `sqrtf`、`(double)`、libm の `sin`、`(float)`。両 WAT は `f32.sqrt → f64.promote_f32 → call …sin → f32.demote_f64`。JS は `Math.fround(Math.sin(Math.fround(Math.sqrt(x))))` 相当。正弦は全ターゲット共通の単一命令ではない。
- とくに両 Wasm の **Double 版** `@math.sin` は、有限入力で引数還元用に `let y = [0.0, 0.0]` を作る。生成 WAT でも wasm は `moonbit.float_array_make_raw` と `moonbit.gc.malloc`、wasm-gc は `array.new_fixed ... 2` と `struct.new` が見える。これは要素の箱詰めではなく作業配列の生成。`step32` に確保がないことを、超越関数を含むレンダー経路全体に外挿できない。
- Float 専用の `@math.sinf` / `cosf` / `expf` / `lnf` / `powf` もある。`sinf` は上記の明示的昇降格とは別実装（`math/trig.mbt` の `trig_reduce → sin_cos_core`）。一方 `expf` は冒頭で `x.to_double()` する。公開シグネチャが Float でも内部の全演算が f32 とは限らない。これらの速度・最大誤差はこのプローブでは測っていない。
- 今回の Native release の C コンパイル指定は `-O2 -ffp-contract=off`。`step32` の機械語は `mulss; addss; movss`（スカラー）であり、融合積和ではなかった。WAT も乗算と加算が別命令、JS も積を先に丸める。インストール済み `math,float,double,builtin` の公開 `.mbti` に `fma` / `mul_add` は見当たらない。別のコンパイラ設定や FFI の可能性まで否定するものではない。
- この 1 要素の関数には複数レーンを同時に計算する命令はなかった。`core/v128/README.mbt.md` は SIMD API を実験的・生成公開インターフェース非掲載とする。型を Float にするだけでは SIMD 採用の証明にならない。実ブロックのループ、自動ベクトル化、ブラウザ JIT の最終コードは未検証。

## 数値の照合結果

4 ターゲットすべてで以下の順に `true` が 8 行。速度や波形品質の比較ではない。

| # | 観測したこと |
|---|---|
| 1, 2 | `16777216 + 1` は Float では `16777216`（この中点で偶数側へ）、Double では `16777217`。 |
| 3 | 最小正の Float サブノーマルに `*1 + 0` を行ってもビット列 `0x00000001`。今回の実行環境ではゼロにならない。別ホストの FTZ/DAZ 設定は未検証。 |
| 4 | `(-0) * 1 + (-0)` は `0x80000000`。数値比較だけでなく符号ビットを検査。 |
| 5, 6 | Float 最大有限値 `0x7f7fffff` を倍にすると `+∞`、その値に `*0 + 0` を行うと NaN。NaN のペイロードや符号は比較しない。 |
| 7 | `(1 + 2⁻²³)² − (1 + 2⁻²²)` は `+0`。積で丸めなければ残る `2⁻⁴⁶` と区別できる。 |
| 8 | `math32(1)` が `(0.84, 0.85)` 内。数学ライブラリ間のビット一致は要求していない。 |

仕様と実装の区別：[MoonBit Fundamentals: Number](https://docs.moonbitlang.com/en/latest/language/fundamentals.html#number) は、実数リテラルの既定を Double（64 bit）、Float を 32 bit と定義する。[Array](https://docs.moonbitlang.com/en/latest/language/fundamentals.html#array) における FixedArray の固定長は JS の格納形式までは指定しない。上記の型幅以外の実装観測は同梱版に限定する。確認箇所は `$HOME/.moon/lib/core/{float/methods.mbt,math/moon.pkg,math/trig_double_sincos_native.mbt,math/trig_double_sincos_non_native_or_js.mbt,math/trig_double_js.mbt}`、Native ABI は `$HOME/.moon/include/moonbit.h` と `lib/runtime/runtime.c`。

# moondspのFloat標準化：何を32 bitにするか（2026-12-08）

**音声サンプルとノード間の信号の標準にはFloatを推奨する。位相、再帰フィルタ、長いサンプル位置、時計まで一律に狭める案は採らない。** もっとも確実な利点はnative・Wasmでのバッファpayloadの削減である。実際のグラフで保存幅だけを変えても一貫して速くはならず、状態まで狭めた実験では遅い変調が停止した。

対象は[moondsp `7c7fcc0`](https://github.com/dowdiness/moondsp/tree/7c7fcc048b4fba4728d2f048d88113ce71bf2ae8)、[Sapling `d2e4191`](https://github.com/dowdiness/sapling/tree/d2e41918327f68248c4442d17a2a9043df99bcd5)、[moonbit-esp32s3 `d3c59b7`](https://github.com/dowdiness/moonbit-esp32s3/tree/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21)。各checkoutがorigin HEADと一致することを確認した。後二者が参照するmoondsp gitlinkはそれぞれ `1e31f60`、`0b9f2c3` で、今回のmainとも過去の基板実測とも版が違う。本調査は製品コードを変更していない。

| 読みたいもの | 成果物 |
|---|---|
| 実装ごとに何を変え、何を残すか | [型・根拠・トレードオフ・検証・確信度の決定表](types.md) |
| どういう公開契約にするか | [ADR-0042：DSP信号はFloat、状態は必要な精度を保つ（Proposed）](../../decisions/0042-float-dsp-signals.md) |
| 他の実装で同じ判断が必要だったか | [DSPライブラリ12系統×11領域の比較と一次資料](libraries.md)、[基板・ホスト・Rust・Mooncakes](platforms.md) |
| コードが実際に何を計算するか | [MoonBitの4ターゲットの生成コード実験](backend/README.md)、[4方式の数値・性能実験と基準データ](bench/README.md)、下記の実グラフ実験 |
| 次の実装をどう判定するか | [Issue案・依存・PR・アルゴリズム別の合否案](migration.md)、本稿末尾の未解決事項 |

## 保存だけを変える実験では、音と速度で異なる結果が出た

**今回実行。** 基準版の `graph/graph_benchmark.mbt` にある2-operator PMを `Dsp::compile` し、未変更版と、`AudioBuffer.data`だけを `FixedArray[Float]` に変えた実験版を別々にビルドした。660 Hzのmodulatorを0.3倍して220 Hz carrierの読出位相に加え、最後にその変調信号もミックスする。各レーンで実際に保存・丸めが起きる。位相・波形計算は両方Doubleのままで、**全面Floatの測定ではない**。実験版の`adopt`はDouble配列を共有できずコピーする。これは計時ループでは使わず、公開実装としても採用しない。

| 実行対象（共有Linux x86-64、48 kHz/128 frames） | 現行D、µs/block | Fレーン＋D演算、µs/block |
|---|---:|---:|
| MoonBit Native | 4.15 | 3.90 |
| JS（Node、非Worklet） | 8.04 | 7.96 |
| Wasm-GC（moon bench、非Worklet） | 5.16 | 5.13 |

各欄は10バッチの平均。Nativeでは別ランで3.92→4.19 µsと順位が逆転した。キャッシュに収まる小グラフ・共有ホスト・順序固定の結果で、差を高速化率として扱わない。Nativeの別ランの `size` で同じgraphテスト実行ファイルのtextは682093→682045 B、data/BSSは同じ。これはテストハーネス込みの値で、ファームウェアのflash削減ではない。[3ターゲットの64/128/256 frames、自己PM、非変調の対照、直接合成の測定値](pm-timing.txt)。ベンチのmin/maxはバッチ平均の幅で、単一callbackの最悪時間ではない。

2048サンプルで、レーン変更のDouble版に対するRMS誤差は4.20346×10⁻⁸、最大絶対誤差1.65078×10⁻⁷、SNR 144.91 dB。別に、サンプル番号から直接 `m=0.3·sin(2π·660n/48000)`、`y=sin(2π·(220n/48000+m))+m` を計算した。Nativeの解析波形とのRMS誤差は現行1.76×10⁻¹³、Fレーン4.20×10⁻⁸。Doubleを正解と置かなくても短区間で同じ結論になる。これは特定の短いパッチの誤差で、可聴性・長時間ドリフト・全エンジンのSNRではない。[Nativeの両波形（CSV gzip）](pm-native.csv.gz)を残した。

**再現。** rootにピン留めSHAと対応する`.mooncakes`、Bash、GNU sed、Python 3と[記載のMoonBit](backend/README.md)が必要。[graph-ab.sh](graph-ab.sh)は新しいscratchに`git archive`を展開し、元checkoutは変更しない。続いて[static-pm](static-pm.mbt.txt)を**その未変更DSP側**に1回だけ追加すれば、静的直結と実グラフの最初のブロックを照合し、準備を含まず両方を計時できる。

```sh
bash docs/performance/float-study/graph-ab.sh native  # または js / wasm-gc
# 上で表示された Results の絶対パスを RUN に設定
cat docs/performance/float-study/static-pm.mbt.txt >> "$RUN/double/graph/graph_benchmark.mbt"
NEW_MOON_MOD=0 moon -C "$RUN/double" bench graph/graph_benchmark.mbt --target native --release -i 29
python3 docs/performance/float-study/poles.py
```

直接合成の48 kHz/256では5.46 µs/block、グラフは7.59 µs/block。22.05/44.1/96 kHzでも同じシグナルを照合した。直結版は一定周波数のstepを事前計算できるが、グラフには音声レートの周波数レーンとノード境界がある。差を単なるディスパッチコストとしない。

## 再帰と時刻は、サンプル幅を決めた後も独立した設計問題になる

- **位相の停止を実測。** [4方式の算術モデル](bench/README.md)で位相0.5から1 mHz・48 kHzを10秒進めると、解析値0.51 turnに対してf32は0.5のまま、Q0.32は0.509947、D位相は0.51だった。[現行 `advance_phase`](../../../dsp/osc.mbt)と同じ有界加算でも、状態付近の半ULPより小さいstepは消える。8声の同モデルでは48 kHz/128で全面D 94.94 ns/frame、全面F 67.78、F信号＋D状態104.54、Q位相＋F 77.12。モデルの処理は1極LPF・指数包絡であり、現行Biquadや線形ADSRの速度ではない。
- **係数だけの反例。** [Biquad::updateとtick](../../../dsp/filter.mbt)の正規化を[poles.py](poles.py)で独立に再計算した。48 kHz・1 Hz・Q=10では分母の `1+a1+a2` がDで1.71346×10⁻⁸、係数だけbinary32に丸めると**厳密に0**。これはフィルタの極が+1に達したことを意味する。23999 Hzでは−1、1 kHz・Q=10⁷では`1−a2=0`。係数をDで設計してFで保存するだけでは安定性を保存できず、状態だけDにしてもこの反例は消えない。これは丸めた分母の計算であり、全入力で発散したという測定ではない。現行の許容域は極端に広く、Dでさえ任意の正のcutoffで無条件に理想応答を保証しない。
- **長い位置は格納の問題。** `SampleStore.memory`は既にFで、[`SamplePlayer::tick`](../../../dsp/sample_player.mbt)は整数位置とfractionをDoubleのpositionから分離し、値をDに拡幅している。音声をFで返せば整数位置の読出しを拡幅する必要はない。一方、48 kHzで約5分50秒の位置2²⁴ではFに1を足しても同じ値になり得る。sample position、transportのInt64、patternのRationalをPCMと同じ幅にする理由はない。
- **時間変化の意味が異なる。** [`ParamSmoother::tick`](../../../dsp/smooth.mbt)は丸めで進まなくなるとtargetを選び、[`ParamRamp::tick`](../../../dsp/ramp.mbt)は整数の残り回数で終値を選ぶ。前者の急な着地と後者の途中の平坦部は、最終値のみを比較すると見逃す。[既存の測定](../2026-09-20-dsp-and-authoring-summary.md)にあるmoving/restingの差は、精度変更そのものの比較ではない。

## Floatは交換形式をそろえるが、コピーを消す契約ではない

外部利用者に約束するのは「チャンネルごとにFloatサンプルを順番に処理し、準備した容量以内をrender中の追加確保なしに埋める」こと。`AudioBuffer`のコピーコンストラクタ、`adopt`の共有、`BufferView`の読取専用は区別する。[SampleStoreへのWasm-GCコピー実測](../2026-11-24-sample-copy.md)では、元から両側がf32でも48万回のJS→Wasm呼出しにwarmで2.6〜3.3 msかかった。今回の実験版JSでも `AudioBuffer::filled` は `new Array(size).fill(Math.fround(init))` 相当で、型注釈だけで`Float32Array`へはならなかった。

C/C++の`float*`、Rustの排他的な`&mut [f32]`、CLAPの各channel pointerをMoonBit管理配列として解放・保持しない。借用を検討できるのは、形式・要素幅・frames・stride・整列・非alias・書込可否・callback中の寿命・GCのアドレス安定性がすべて確認できる経路だけ。それ以外はホスト層で事前確保した領域へ一度コピーし、そのループでinterleave・PCM16飽和・必要な拡幅を済ませる。Nativeの配列レイアウト検証は所有権検証の代わりにならない。

Rustの[Rodio `Sample`](https://github.com/RustAudio/rodio/blob/685e05765c2aff8fbb51e32cda5b18428d09ffbe/src/common.rs#L20-L50)は既定f32、`64bit` featureでf64。MoonBit移植の `Double?` とは別契約。WAV `IeeeF64`とPCM32の全bitを扱う[offline codec](../../../codec/wav/pkg.generated.mbti)は幅を保ち、グラフへ取り込む段階でのみ損失を伴う変換を行う。

## 出荷前に残る判断

1. **RP2350とESP32-S3で現行mainを比較する。** [実機記録と再測定手順](platforms.md)を再利用する。RP2350の旧版4 PM声は休止時8040 µs/256、48 kHz締切5333 µsを超える。ESP32-S3の9次多項式では7.28→0.48 µs/sampleというFloat優位の実測があるが、同じ基板の`@math.sinf`には約24万回のループ割当がある。位相・sin近似・PCM変換を別々に変更する。今回のorbには基板がなく、移行後の実用声数は未測定。
2. **締切、電力、コードサイズを分ける。** 単一CPUでの加乗算throughputを、依存する除算・sqrt・ライブラリsinのlatencyに換算できない。Native/Armの命令列・リンクした数学関数、SIMD有無、リングのSRAM/外部RAM配置を記録。blockごとにrender/control/convert、時刻差とDMA underrun、最大・p99・締切超過数を記録し、1/2/4/8声を実際に試す。最悪**観測**値はWCET証明ではない。電力は同一クロック・音声負荷・I/Oで電源電流を積分しidle差とJ/frameを測る。各基板・各演算の一律cycle値、電力削減率は不明。
3. **音質と安全性の未測定域を閉じる。** 高Qでの長時間IR・フィードバックtail、最遅LFO、変調時のspur、微小音・denormal時のコールバック分布、AudioWorkletでのGC/underrun、CLAP実hostでの寿命を候補実装で検証する。主観評価は音量一致・ブラインドで別記し、解析値の代用としない。[アルゴリズム別のゲート](migration.md)を満たすまで、低精度の状態・数学関数の一括採用を保留する。

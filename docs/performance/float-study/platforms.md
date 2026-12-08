# 音声ブロックの精度と締切：基板・ホスト別の根拠（2026-12-08）

ESP32-S3 には `Float` の実機比較があり、RP2350 には `Double` を使った楽器が実際に締切を守った例と破った例の両方がある。前者の速度比を全 DSP に、後者の声数を別のチップに外挿しない。以下の「実機」はリンク先の測定者の記録であり、今回基板を接続して測定した値ではない。

## 基板の仕様と再生実測

| 対象 | 仕様・入出力 | 実測で言えること |
|---|---|---|
| RP2040 | [仕様](https://datasheets.raspberrypi.com/rp2040/rp2040-datasheet.pdf)：Cortex-M0+ ×2、通常 133 MHz、264 KiB SRAM、ハードウェア FPU なし。Pico Extras の [`audio_i2s_setup` / `audio_i2s_connect`](https://github.com/raspberrypi/pico-extras/blob/52fd7a786ce47c989afeaee67e0c6aebee56ed2d/src/rp2_common/pico_audio_i2s/include/pico/audio_i2s.h#L118-L172) はバッファプールと I2S 出力を接続する。 | 今回の資料では RP2040 上の moondsp 計測なし。整数・テーブル・浮動小数点を同じ PCM 誤差条件で計る対象。 |
| RP2350 / Pico 2 H | [仕様 §§3.6.2, 3.6.2.9, 3.6.4](https://pip-assets.raspberrypi.com/categories/1214-rp2350/documents/RP-008373-DS-3-rp2350-datasheet.pdf)：150 MHz、520 KiB SRAM。Arm Cortex-M33 の単精度 FPU と倍精度コプロセッサ DCP は別。DCP は命令列で加減乗除・平方根などを**加速**するが、完全な倍精度 FPU ではなく、`sin`/`pow` の専用命令でもない。標準命令列は入出力の非正規化数をゼロにし、通常の丸めは最近接偶数。`ddiv_fast` / `dsqrt_fast` は常に正しく丸めるわけではない。Arm SDK の結果を Hazard3 に適用しない。 | [CHROMA 実機、使用 SHA・ツール版・内訳](https://github.com/dowdiness/sapling/blob/d2e41918327f68248c4442d17a2a9043df99bcd5/docs/hardware-validation/pico2h-2026-12-06-chroma-01.md#L3-L94)。150 MHz で `math_sin` 1.57、`osc_sine` 2.75 µs/call。256 frames の A3 render は 5,731 µs。48 kHz 予算 5,333 µs を超すのは**ベンチからの予測**で、その設定の楽器は再生していない。22.05 kHz 実再生は A3 最悪 74.1%、10 分 underflow 0（大半は同じ和音）。B4 は和音変更時に最悪 110.9%、underflow 30、異音あり。heap peak 一定でもループ割当は存在する。別の [48 kHz/64 成功例](https://github.com/dowdiness/sapling/blob/d2e41918327f68248c4442d17a2a9043df99bcd5/docs/hardware-validation/pico2h-2026-11-30-audio-blocks.md#L5-L25) は既製ブロックの再生のみ。 |
| ESP32-S3 / XIAO | [仕様](https://documentation.espressif.com/esp32-s3_datasheet_en.pdf)：LX7 ×2、最大 240 MHz、512 KiB 内蔵 SRAM、単精度 FPU、専用 SIMD。SIMD の存在は自動ベクトル化を意味しない。 | 下表の 5 秒実測とは別に、[demo の 60.5 分試験](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/docs/hardware-validation/xiao-esp32s3-2026-12-06-audio.md#L7-L53)は work p99 最大 1,791 µs、max 3,127 µs。2,667 µs 超過 2,948 blocks でも DMA の余裕により queue overflow 0、loop alloc 0。内部 loopback は 48 kHz/128 で 143,488 frames 一致。[ピンの PCNT](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/docs/hardware-validation/xiao-esp32s3-2026-12-06-audio.md#L72-L86) は BCLK 1,536,003 Hz。共通水晶なので絶対周波数は未検証。アンプなしで、聴感試験ではない。 |
| Daisy Seed / STM32H750 | [製品仕様](https://docs.daisy.audio/hardware/Seed/)：480 MHz Cortex-M7、64 MB 外部 SDRAM、stereo 24-bit/96 kHz。libDaisy の [ビルド設定](https://github.com/electro-smith/libDaisy/blob/03fa8c517bb8e81d2f4a26245b28b822d0197afd/core/Makefile#L90-L115) は `fpv5-d16`。codec は 24 bit でも [`AudioCallback` は planar `float**`、別形式は interleaved `float*`](https://github.com/electro-smith/libDaisy/blob/03fa8c517bb8e81d2f4a26245b28b822d0197afd/src/hid/audio.h#L51-L85)。 | moondsp の実機速度・声数は今回未確認。SDRAM 容量、codec の bit 数、クロックから締切を推定しない。 |

### ESP32-S3：同じ近似式で何が変わったか

[240 MHz、48 kHz/128 frames、各約 5 秒の基板表](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/docs/hardware-validation/xiao-esp32s3-2026-12-05-audio.md#L47-L101)。時刻は render と PCM 変換で別々に取得している。

| 実装 | render µs/sample | 変換 µs/frame | 平均負荷 | loop allocs |
|---|---:|---:|---:|---:|
| moondsp `block_sine` (`Double`) | 10.82 | 1.63 | 60% | 0 |
| moondsp `glide_sine` | 12.41 | 1.63 | 68% | 0 |
| `float_sinf`（core `@math.sinf`） | 7.46 | 0.35 | 38% | 239,999 |
| `poly_double` | 7.28 | 1.65 | 43% | 0 |
| `poly_float` | 0.48 | 0.37 | 4% | 0 |

* **何の 15 倍か。** 7.28/0.48 は多項式 oscillator の render 比。二つとも位相を ±π/2 に折り返し、9 次 Taylor 多項式を Horner 評価する。[係数と演算順](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/examples/moondsp/bench/main.mbt#L49-L102)。ただし [位相・increment・出力配列の型も変わり](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/examples/moondsp/bench/main.mbt#L104-L176)、Float は関数フィールド、Double は直接呼ぶ。単一乗算や元の moondsp graph の速度比ではない。
* **精度。** 正確な位相・実数演算での打切り誤差上限は `(π/2)^11/11! ≈ 3.599e-6`。本調査で `p=i/2^20, 0≤i<2^20` の各点を独立に評価し `Math.sin(2πp)` と比較したところ最大絶対誤差は Double `3.543e-6`、Float `3.645e-6`（上記係数、`Math.fround` で各積・和・係数を丸め、FMA なし）。これはソースコメントの `<4e-6` と整合する**ホスト上の点検**で、Float 全域の証明や基板出力の長時間位相誤差・THD+N 測定ではない。連続発音では phase の丸め・PCM16 の量子化も別に検証する。
* **割当。** [`float_sinf` と `poly_float` は同じ `FloatOscillator`/`float_fill`、同じ事前確保バッファを使う](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/examples/moondsp/bench/main.mbt#L224-L268)。異なるのは渡す sine 関数。`239,999` は約 24 万サンプルに対する**実測差**であり、原因を全 Float 演算・すべての libm に帰さない。[カウンタ](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/playback/playback.mbt#L62-L83)は window の `fill + output.write` 前後の MoonBit allocations の差。初期化・レポート生成・C 側の一般ヒープは対象外。

## ブラウザ、デスクトップ、Mooncakes の境界

| 境界 | 確認した契約と注意点 |
|---|---|
| Desktop SIMD / Wasm SIMD | [Highway の target 表](https://github.com/google/highway/blob/e357fd6225b354bc496f2ace95a93d393559ef4a/README.md#L210-L239)。AVX2 256 bit は 8×f32 / 4×f64、AArch64 NEON・Wasm SIMD128 は 4×f32 / 2×f64。レーン数は速度比ではない。独立 voice/channel を束ね、依存する filter の時間方向と区別。dispatch、端数、非整列、変換、scalar 対照を含めて測る。 |
| Web Audio | [`outputs[port][channel]` は `Float32Array`](https://github.com/WebAudio/web-audio-api/blob/42e974ad6a627b8791e75e876dd00a181929ab7f/index.bs#L11465-L11474)。[仕様草案](https://github.com/WebAudio/web-audio-api/blob/42e974ad6a627b8791e75e876dd00a181929ab7f/index.bs#L782-L800)の既定 quantum は 128、hardware 指定もある。[moondsp の現在の契約](../../browser-api-contract.md)は実 context rate、128 以外は processor failure。外側の f32 は Wasm 内部に f32 を強制せず、ゼロコピーも保証しない。 |
| CLAP | [ポートごとに planar `data32` または `data64`](https://github.com/free-audio/clap/blob/e0657772aac32bb40ab383d9bc2e342ee77aab6a/include/clap/audio-buffer.h#L25-L33)、[呼出しごとに `frames_count`](https://github.com/free-audio/clap/blob/e0657772aac32bb40ab383d9bc2e342ee77aab6a/include/clap/process.h#L32-L60)。広告する精度、バッファの所有者、最大 frame 数を明示する。仕様は moondsp prototype の DAW 対応証明ではない。 |
| Rust CPAL / Rodio | CPAL [`build_output_stream<T>`](https://github.com/RustAudio/cpal/blob/0fe035a5fdf12c8eb9fe1640edd187e60106ae23/src/traits.rs#L473-L521) は借用 `&mut [T]`、Rodio [`Source`](https://github.com/RustAudio/rodio/blob/685e05765c2aff8fbb51e32cda5b18428d09ffbe/src/source/mod.rs#L184-L218) は interleaved sample iterator＋channels/rate。Rust ABI と MoonBit の配列は別。 |
| [moonbit-community/moon_cpal 0.11.9](https://mooncakes.io/api/v0/modules/moonbit-community/moon_cpal) | native-only。移植の [`build_output_stream_f32`](https://github.com/moonbit-community/moon_cpal/blob/225228e1612f9323a25cd4c1e917c25ba351f465/spec/impl_platform.mbt#L292-L315) は callback 初回・長さ変更時に scratch を確保、以後もゼロ化して [`Data::write_f32`](https://github.com/moonbit-community/moon_cpal/blob/225228e1612f9323a25cd4c1e917c25ba351f465/core/cpal_data.mbt#L686-L701) でバイト列へ書き戻す。Rust と同じゼロコピー・無割当契約とは言えない。 |
| [Milky2018/moon_rodio 0.3.8](https://mooncakes.io/api/v0/modules/Milky2018/moon_rodio) | native 再生の外側。依存先は上のモジュールでなく[旧名 `Milky2018/moon_cpal@0.11.8`](https://github.com/moonbit-community/moon_rodio/blob/f6f149aceeadb4d7dcbcf7abc23af7fcd8c0e7d6/moon.mod#L1-L9)。移植の [`Source::next() -> Double?`](https://github.com/moonbit-community/moon_rodio/blob/f6f149aceeadb4d7dcbcf7abc23af7fcd8c0e7d6/pkg.generated.mbti#L1888-L1895) は sample 単位で block writer ではない。 |
| 関連モジュール | [`Sakuraqwq1/moonaudio@0.3.2`](https://github.com/Sakuraqwq1/moonaudio/blob/7cc8ad553f92b5bddc63a36ddb1a5194430e3f49/pkg.generated.mbti#L8-L27) は `decode(Bytes)`、[`hwlxmm/dsp@0.1.0`](https://github.com/hwlxmm/moonbit-dsp/blob/44fb1ac88917b0c13e209b9566679565a1ed80c4/src/fft/pkg.generated.mbti#L11-L29) は radix-2/4 FFT など。デコード・数値対照の候補で RT 対応の証拠ではない。 |

### `maya0513/audio` は何を、どの型で処理するか

[Mooncakes 0.2.0](https://mooncakes.io/api/v0/modules/maya0513/audio)。調査 SHA `dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547`。純メモリの DSP で、入出力デバイスやホストの借用バッファを提供するものではない。

| 処理 | ソースから確認した実装 |
|---|---|
| 発振 | [`Oscillator`](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/oscillator/oscillator.mbt#L22-L142) は Double 位相、sine は `@math.sin`、saw/square は適用範囲内で polyBLEP。`next_sample` は状態更新、`render(count)` は毎回結果配列を作る。別の [`TableOscillator`](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/oscillator/oscillator.mbt#L309-L336) は隣接テーブル値を線形補間して wrap。 |
| フィルタ | [Biquad](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/filter/filter.mbt#L82-L159) は Double の x1/x2/y1/y2 を用いる直接形。`process_block` は係数と履歴をローカルに保持し出力配列を確保。[SVF](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/filter/filter.mbt#L337-L409) は Double の二つの積分器状態で low/band/high を返す。 |
| 包絡 | [ADSR](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/envelope/envelope.mbt#L106-L181) は sample 数を基準に線形補間し Double level を返す。通常 trigger と現在値からの再 trigger、現在値からの release を区別する。 |
| Delay / FIFO | 公開実装として確認したのは [Double の `RingBuffer`](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/ringbuffer/ringbuffer.mbt#L30-L106)。容量を生成時に確保し、満杯時の push は上書きせず false、pop は最古値。補間タップ、feedback、wet/dry を持つ delay effect はこの版には見当たらない。FIFO を delay の性能実測とみなさない。 |
| ミックス | [`AudioBuffer`](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/buffer/buffer.mbt#L16-L42) は frame-major interleaved `Array[Double]`。[`mix`](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/buffer/buffer.mbt#L137-L165) は channels/frames/rate 一致を要求し、新配列へ加算する（自動 clip なし）。 |
| FFT / FIR | [FFT](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/fft/fft.mbt#L99-L168) は Double 実部・虚部の作業配列と twiddle table を使い Complex 配列を返す。[FIR](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/fir/fir.mbt#L92-L150) は直接畳み込みとゼロ詰め FFT 畳み込みを実装。いずれも事前確保済みの RT プラン API と同一ではない。 |

同プロジェクトの [x86-64 native 同セッション測定](https://github.com/maya0513/audio.mbt/blob/dfd6e3d8ced6f99d7f5a116c70216f8ccb3bb547/docs/benchmarks.md#L65-L100) では `Double` のままループを変更し、oscillator 4096 samples が 206/177 → 59/58 µs、biquad が 73/74 → 27/30 µs。これは精度変更でも SIMD の検証でもない。型を変える前に配列確保・係数ロード・ループ構造を統制する対照として使える。

## 基板上で結果を再現する手順（本調査では未実施）

1. **版を固定する。** 下のコマンドは各外部 checkout で実行する。`git rev-parse HEAD; git submodule status`、ツールチェーン、クロック、最適化、FPU/ABI、基板・codec、バッファ段数を raw log と保存する。参照した文書の SHA は歴史的なファームウェアの SHA ではない。例：上記 CHROMA 測定は firmware `e3d677a` (A3/B3) / `9958652` (B4)、moondsp `6eaf137`、Pico SDK 2.1.1、GCC 13.2.1。
2. **Pico 2 H。** [配線・ビルド手順](https://github.com/dowdiness/sapling/blob/d2e41918327f68248c4442d17a2a9043df99bcd5/examples/audio_tone_pico2h_backend/README.md#L15-L59)どおり DAC DIN=GP9、BCK=GP10、WSEL=GP11、共通 GND。最初に固定 tone の UF2、次に `examples/knob_synth/dsp_bench_pico2h_backend`（無音の部品別ベンチ）、最後に実楽器。Pico SDK 2.1.1 を `PICO_SDK_PATH` に設定し、例えば次を実行する。RP2040 は別ターゲットでビルドし、Pico 2 用 UF2 を使わない。

   ```sh
   cmake -S examples/audio_tone_pico2h_backend -B _build/audio64 -G Ninja \
     -Dpicotool_DIR="$HOME/picotool-2.1.1/lib/cmake/picotool" \
     -DSAPLING_AUDIO_SAMPLE_RATE=48000 -DSAPLING_AUDIO_BLOCK_FRAMES=64
   cmake --build _build/audio64
   ```

3. **XIAO ESP32-S3。** [基板側の手順](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/docs/audio.md#L10-L104)：`ESPPORT` を合わせ、D3–D5 を未接続で `just flash i2s_selftest`、`just monitor`。bit 比較と BCLK/WS を確認後、USB を外して microSD を抜き、MAX98357A の DIN/LRC/BCLK を D10/D9/D8 に接続。スピーカーは差動出力端子間のみ。`just flash audio_tone` → monitor → `just flash examples/moondsp/bench` → monitor → `just flash examples/moondsp/demo` → monitor。[IDF ラッパー](https://github.com/dowdiness/moonbit-esp32s3/blob/d3c59b7199a6f522bebfd76ace1e3ad8f8b51e21/i2s/esp_idf.c#L4-L15)は `i2s_channel_write` で DMA 所有バッファにコピーする。書込み待ちを render 時間としない。
4. **Daisy・desktop・Web。** 前者は [`SetAudioBlockSize` → `StartAudio`](https://github.com/electro-smith/libDaisy/blob/03fa8c517bb8e81d2f4a26245b28b822d0197afd/src/daisy_seed.h#L61-L98)、後二者は実デバイス callback・実ブラウザ `AudioContext` で、無音、既知 tone、和音保持、連続 retune、停止/再開の順に実行。`N/fs` を締切とし、render・PCM 変換・I/O wait の p50/p99/max、締切超過数と実 underflow 数の両方、ループ割当、stack/heap、出力誤差を保存。報告処理は callback 外に出す。内部 loopback、外部キャプチャ、聴取を別の合否欄にする。

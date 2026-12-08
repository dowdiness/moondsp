# DSP ライブラリ12系統の浮動小数精度：信号線・状態・境界を分けて読む

**音声バッファが f32 でも、位相や再帰状態まで f32 とは限らない。** SuperCollider は `float**` の信号線上で、表引き発振器には整数位相、再帰発振器には f64 の履歴を使う。逆方向の例もある。DaisySP の遅延線は保存型を `double` にしても Hermite 補間係数は f32 のままである。以下は moondsp の型選択を比較するための上流ソース調査で、moondsp の性能・聴感・実装についての測定結果ではない。

## 11領域の比較表

読みやすさのため同じ12行を2表に分けた。各セルは**下記で特定した関数または境界**の結果であり、ライブラリ内の全実装を代表しない。`T` はテンプレートの実型、`S` は Pure Data のビルド時 `t_sample`。**未確認**は適用可能性を否定しない。**N/A** は対象にその責務を置かないこと（部品ライブラリのホスト時刻・プラグイン ABI）を表す。ABI 欄は形式の安定性の認定ではなく、ホストまたはランタイムがサンプルを交換する呼出境界。FFT の型は明示しない限り公開入出力型で、全バタフライの中間精度ではない。

| 系統 | ①音声バッファ | ②発振器 | ③フィルタ | ④エンベロープ | ⑤遅延 | ⑥ミキサー |
|---|---|---|---|---|---|---|
| DaisySP | 遅延履歴 `T[]` | 位相・増分 f32 | SVF 状態 f32 | ADSR 履歴・係数 f32 | 整数位置＋f32 小数・Hermite 係数 | CrossFade 入力・係数 f32 |
| JUCE | processor f32／f64 | 位相は要素型 | [IIR の状態と算術は SampleType](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_dsp/processors/juce_IIRFilter_Impl.h#L139-L160) | ADSR 値・rate f32 | dry 補償線 `T` | dry/wet 信号・gain `T` |
| Faust | 非交互 `FAUSTFLOAT**` | 未確認 | 生成 LPF の履歴・演算 f32 | 未確認 | 同 LPF の遅延状態 f32 | 未確認 |
| mimium | VM f64、CPAL f32 | `self` の正規化位相 | 標準 one-pole 再帰 | 未確認 | VM は f64 指定→整数サンプル | 未確認 |
| SuperCollider | UGen f32 | SinOsc 位相 i32／FSinOsc 履歴 f64 | Lag 系履歴 f64 | Grain 再帰 f64 | 未確認（PlayBuf の再生位相は f64） | Grain パン係数 f32、総和は未確認 |
| Pure Data | `S`（既定 f32） | phasor 位相 f64 | [biquad~ は係数・状態・積和とも S](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/d_filter.c#L378-L432) | [vline~ の区間時刻・値・増分は f64、目標と出力は S](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/d_ctl.c#L217-L266) | 4点補間の履歴・小数部 `S` | 加算 API `S` |
| Csound | `cs_float`（既定 f64） | [phasor は内部位相 cs_double、出力丸めで1になる場合のみ0を返す](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/OOps/ugens2.c#L155-L199) | [biquad は cs_double で正規化・積和、出力 cs_float](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/Opcodes/biquad.c#L53-L80) | 未確認 | [vdelay の履歴 cs_float、読出位置 cs_double、整数cursor](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/OOps/vdelay.c#L52-L95) | 未確認 |
| Max / gen~ | 内部 data f64／外部 buffer~ f32 | gen~ 演算 f64¹ | 同左¹ | 同左¹ | gen~ 演算 f64¹、配置未確認 | gen~ 演算 f64¹ |
| CMSIS-DSP | カーネル別（例 Q31、Q15） | 未確認 | Q31 biquad に広い状態 | 未確認 | 未確認 | 未確認 |
| ESP-DSP | カーネル別（例 f32、s16） | 未確認 | f32 biquad、履歴 f32 | 未確認 | 未確認 | 未確認 |
| Signalsmith DSP | リング `vector<T>` | 未確認 | biquad 設計 f64、保存・再帰 `T` | 未確認 | 線形補間の小数部・値 `T` | 係数 `T`、出力先に累積 |
| iPlug2 | `sample**`（既定 f64） | 位相・増分 f64、出力 `T` | 未確認 | 未確認 | 未確認 | 未確認 |

| 系統 | ⑦FFT | ⑧リサンプリング | ⑨平滑化 | ⑩時刻・時間基準 | ⑪ホスト／ランタイム境界 |
|---|---|---|---|---|---|
| DaisySP | 未確認 | 未確認 | 未確認 | 発振器 SR・逆数 f32、ホスト時刻 N/A | N/A：ここでは DSP 部品のみ |
| JUCE | `Complex<float>`／f32 配列 | [GenericInterpolator の履歴 f32、再標本化位置 f64、補間に渡す小数部 f32](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_audio_basics/utilities/juce_GenericInterpolator.h#L370-L394) | `SmoothedValue<T>`、秒→整数ステップ | ramp 秒・SR は f64 | f32 既定、f64 は opt-in |
| Faust | 未確認 | 未確認 | 未確認 | 時刻付き呼出は f64 μs | `compute(int, FAUSTFLOAT**, FAUSTFLOAT**)` |
| mimium | 未確認 | 未確認 | 標準 `smooth` は係数 0.95 の one-pole | サンプル数 u64→言語値 f64 | CPAL 入出力の両方向で明示変換 |
| SuperCollider | 未確認 | 未確認 | Lag 係数・状態 f64 | SR、sample/block duration は f64 | Unit 入出力 `float**` |
| Pure Data | `mayer_fft` 等は `S*` | 線形 upsample 小数部 `S` | 未確認 | phasor の周波数変換 `t_float`、絶対時計未確認 | external の `t_signal` はビルド幅依存 |
| Csound | 未確認 | 未確認 | 未確認 | 現在サンプル位置 i64 | spin/spout は `cs_float*` 系、単精度内部 ABI の識別 bit |
| Max / gen~ | ホスト FFT は未確認 | 未確認 | gen~ 演算 f64¹ | 更新頻度は演算ごと、絶対時計未確認 | MSP `perform64` は `double**`、export は別境界 |
| CMSIS-DSP | f32、f64 別 API | Q15 FIR、64-bit 積和→飽和 | 未確認 | N/A：ブロックカーネル | N/A：ホスト ABI でなく型別 C 関数 |
| ESP-DSP | 複素 f32、複素 s16 別 API | 多レート FIR：f32 和／s16 広幅整数和 | 未確認 | N/A：ブロックカーネル | N/A：ホスト ABI でなく型別 C 関数 |
| Signalsmith DSP | 複素 `T`、既定 f64 | 2倍 FIR：設計 f64、和 `T` | 未確認 | N/A：対象部品にホスト時計なし | N/A：C++ テンプレート部品 |
| iPlug2 | 未確認 | 未確認 | 係数 f64、ブロック版は `T` に変換 | ホスト sample position・PPQ は f64 | `AttachBuffers` でホスト両幅を扱う |

¹ Cycling ’74 が **Max 内の gen~ パッチ**に対して文書化した演算精度。個別オペレータの非公開フィールドまで読んだという意味ではない。外部 `buffer~` の保存型、Max の他のオブジェクト、生成 C++ の任意のターゲットへは一般化しない。

## 一次資料と読み取り

版指定のない比較のため、取得した各上流のコミットをリンクに固定した。設計理由は上流が述べた場合だけ記す。

### DaisySP

[`Oscillator`](https://github.com/electro-smith/DaisySP/blob/2c72eaf9eac5fc0dca1919d65d606da907832618/Source/Synthesis/oscillator.h#L105-L121) はサンプル出力と `phase_`, `phase_inc_`, `sr_recip_` がすべて `float`。[`Svf`](https://github.com/electro-smith/DaisySP/blob/2c72eaf9eac5fc0dca1919d65d606da907832618/Source/Filters/svf.h#L34-L83) のフィルタ状態、[`Adsr`](https://github.com/electro-smith/DaisySP/blob/2c72eaf9eac5fc0dca1919d65d606da907832618/Source/Control/adsr.h#L87-L100) の現在値・時間・係数、[`CrossFade::Process`](https://github.com/electro-smith/DaisySP/blob/2c72eaf9eac5fc0dca1919d65d606da907832618/Source/Dynamics/crossfade.cpp#L9-L37) の入力・係数・戻り値も f32。一方、[`DelayLine<T,max_size>`](https://github.com/electro-smith/DaisySP/blob/2c72eaf9eac5fc0dca1919d65d606da907832618/Source/Utility/delayline.h#L60-L126) は履歴 `T`、書込位置・整数遅延 `size_t`、小数遅延 `float`。`ReadHermite` の `c`, `v`, `w`, `a`, `b_neg` も明示的に `float`。ライブラリ全体に f32 必須の契約がある、あるいはこの選択が最速だという証拠ではない。

### JUCE

[`AudioProcessor`](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_audio_processors_headless/processors/juce_AudioProcessor.h#L688-L720) は既定 single。double 対応を宣言する実装は double overload を実装し、`prepareToPlay` で選択精度に合うバッファを確保する。[`Oscillator`](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_dsp/widgets/juce_Oscillator.h#L248-L256) は位相・周波数平滑化とも `NumericType`。[`ADSR`](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_audio_basics/utilities/juce_ADSR.h#L302-L308) は SR が f64 でも現在値と各区間の増減量は f32。[`DryWetMixer`](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_dsp/processors/juce_DryWetMixer.h#L121-L133) は dry バッファ・補償遅延線・平滑化ゲインが `SampleType`。[`SmoothedValue::reset`](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_audio_basics/utilities/juce_SmoothedValue.h#L264-L287) は f64 の秒と SR から整数ステップを求める。一方、公開 [`dsp::FFT`](https://github.com/juce-framework/JUCE/blob/ae9ad0d7bc5f7a96d11c69b23c1560132aadb99a/modules/juce_dsp/frequency/juce_FFT.h#L67-L115) の実数・複素インターフェースは f32。ホストに f64 を公開しても FFT まで f64 にはならない。

### Faust

標準 C++ architecture の [`dsp::compute`](https://github.com/grame-cncm/faust/blob/d79d393e917be3ab9ac3c63d9b0ed95080cbf6aa/architecture/faust/dsp/dsp.h#L180-L204) は非インターリーブの `FAUSTFLOAT**`、長さは `int`。時刻付き overload は `double date_usec` を取り、既定実装は時刻を使わず通常版を呼ぶ。[外部型の既定](https://github.com/grame-cncm/faust/blob/d79d393e917be3ab9ac3c63d9b0ed95080cbf6aa/architecture/faust/dsp/dsp.h#L32-L37) は `float`。生成器は[内部の `ifloat()` と外部の `xfloat()` を区別](https://github.com/grame-cncm/faust/blob/d79d393e917be3ab9ac3c63d9b0ed95080cbf6aa/compiler/generator/floats.cpp#L343-L380)する。[生成済み LPF](https://github.com/grame-cncm/faust/blob/d79d393e917be3ab9ac3c63d9b0ed95080cbf6aa/tests/impulse-tests/reference/LPF.cpp1#L97-L117) は `FAUSTFLOAT` 入力を `float` に変換して再帰を計算し、出力を `FAUSTFLOAT` に戻す。この生成例では外部型の変更と内部演算の変更は別である。全 backend の既定値を示すものではない。

### mimium

Rust 実装の [VM ドライバ](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/crates/lib/plugins/mimium-audiodriver/src/driver.rs#L110-L132) は f64 サンプルを `u64` の VM スロットと交換。CPAL 境界では[入力 f32→f64](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/crates/lib/plugins/mimium-audiodriver/src/backends/cpal.rs#L277-L324)、[出力 f64→f32](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/crates/lib/plugins/mimium-audiodriver/src/backends/cpal.rs#L214-L257) を明示する。[時刻と SR](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/crates/lib/plugins/mimium-audiodriver/src/runtime_fn.rs#L25-L49) の保持は `AtomicU64` と `AtomicU32`、言語への返却は f64。[標準 phasor](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/lib/osc.mmm#L1-L14) は前回値に `freq/samplerate` を足して 1 で折り返す。[`smooth`](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/lib/filter.mmm#L1-L17) は係数 0.95 の one-pole。[VM 遅延線](https://github.com/mimium-org/mimium-rs/blob/d7b0b6b907df8f6b40cd42de90b9215f5652fc6a/crates/lib/mimium-lang/src/runtime/vm/ringbuffer.rs#L31-L48) は f64 の遅延指定を clamp 後 `u64` にして1要素を読む。浮動小数で時間指定できても、小数サンプル補間は行わない。

### SuperCollider

サーバー UGen の [`Unit::mInBuf/mOutBuf`](https://github.com/supercollider/supercollider/blob/51f74f0ee0f5f52a3646fa3631d19b709de3252c/include/plugin_interface/SC_Unit.h#L46-L60) は `float**`。[`Rate`](https://github.com/supercollider/supercollider/blob/51f74f0ee0f5f52a3646fa3631d19b709de3252c/include/plugin_interface/SC_Rate.h#L27-L40) は SR、サンプル周期、ブロック期間、rad/sample を f64 で持つ。[`SinOsc` と `FSinOsc`](https://github.com/supercollider/supercollider/blob/51f74f0ee0f5f52a3646fa3631d19b709de3252c/server/plugins/OscUGens.cpp#L73-L96) は同じサインでも表引き位相は i32、再帰係数・履歴は f64。[`Lag` 系](https://github.com/supercollider/supercollider/blob/51f74f0ee0f5f52a3646fa3631d19b709de3252c/server/plugins/FilterUGens.cpp#L43-L76) は f64 の係数・履歴。[`PlayBuf` と `Grain`](https://github.com/supercollider/supercollider/blob/51f74f0ee0f5f52a3646fa3631d19b709de3252c/server/plugins/DelayUGens.cpp#L43-L60) は再生位相 f64、grain のエンベロープ再帰 f64、パン係数 f32、残数 `int`。同一の UGen の中でも状態の用途で型が異なる。

### Pure Data

[`PD_FLOATSIZE`](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/m_pd.h#L144-L162) は未指定なら 32、64 ビルドでは `double`。[`t_signal::s_vec`](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/m_pd.h#L711-L738) は `t_sample*`、[加算・FFT・再標本化の公開関数](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/m_pd.h#L759-L809) にもこの型が出る。[`phasor_perform`](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/d_osc.c#L87-L111) は `t_float` の入力×変換係数を `double dphase` に累積して `t_sample` に出力。[`sigvd_perform`](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/d_delay.c#L343-L386) は4点補間の履歴・小数部 `t_sample`、整数オフセット `int`。[線形 upsample](https://github.com/pure-data/pure-data/blob/35d40769d4d6130c017c6fddc93ed74c8dabf0f6/src/d_resample.c#L72-L97) も整数添字と `t_sample` の小数部を区別する。

### Csound

[ビルド既定](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/CMakeLists.txt#L233-L240) は `USE_DOUBLE=ON`。[`csound_types.h`](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/include/csound_types.h#L13-L48) は区別の目的も明記する。音声・opcode 引数 `cs_float` は `USE_DOUBLE` 時に f64、通常は倍精度を要する内部計算用 `cs_double` は `USE_FLOAT` 時だけ f32。したがって **両方 OFF なら信号 f32／内部型 f64**。`MYFLT` は互換名。内部型を f32 にしたプラグイン ABI を bit 7 で識別し、旧ローダーにも拒否させる。[ホストの spin/spout](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/include/csound.h#L811-L832) は `cs_float*` 系、[現在時刻](https://github.com/csound/csound/blob/af9c7fcbbc43865cced75663e66594dc8b8d5a12/include/csound.h#L460-L478) は i64 のサンプル数。個々の opcode の状態型は、この共通ヘッダだけからは決められない。

### Max / gen~

[Max SDK の `t_perfroutine64`](https://github.com/Cycling74/max-sdk-base/blob/c03a2922a2a8ff149165a1e2ea134e9321d6e202/c74support/msp-includes/z_dsp.h#L166-L172) は `double** ins/outs`、フレーム数は整数。[Cycling ’74 の Max 8 仕様](https://docs.cycling74.com/legacy/max8/vignettes/gen_overview) は gen~ の演算とローカル `data` を f64、外部 MSP `buffer~` の読書きを f32 との変換として区別する。また param にのみ依存する計算などは効率のためベクトルレートへ落とすと記す。**更新頻度と演算精度は別**である。一方、[公開 export ラッパー](https://github.com/Cycling74/gen-plugin-export/blob/01660926fe4f10c1b87d2724b00e265c3ea5ed7b/misc/Source-Plugin/PluginProcessor.cpp#L177-L205) は別バッファにコピーし、`C74_GENPLUGIN::perform` 後に戻す。[生成本体は利用者が export する](https://github.com/Cycling74/gen-plugin-export/blob/01660926fe4f10c1b87d2724b00e265c3ea5ed7b/README.md#L35-L45)。したがって上記 Max 内の仕様と、あらゆる export 先の具体的な状態配置は同一視しない。

### CMSIS-DSP

[`arm_biquad_cascade_df1_32x64_q31`](https://github.com/Arm-software/CMSIS-DSP/blob/9f64ba31591e527c505951943b4b95b0eb2f834b/Source/FilteringFunctions/arm_biquad_cascade_df1_32x64_q31.c#L39-L52) は Q31 入出力、1.31 係数、広い再帰状態を組み合わせる。**上流が明記した意図**は量子化雑音の低減、特に極が単位円に近い低カットオフでの改善。ここでいう double precision は浮動小数 `double` ではない。[2.62 積和はガード1 bit で overflow 時は wrap](https://github.com/Arm-software/CMSIS-DSP/blob/9f64ba31591e527c505951943b4b95b0eb2f834b/Source/FilteringFunctions/arm_biquad_cascade_df1_32x64_q31.c#L160-L175)。一方 [`arm_fir_interpolate_q15`](https://github.com/Arm-software/CMSIS-DSP/blob/9f64ba31591e527c505951943b4b95b0eb2f834b/Source/FilteringFunctions/arm_fir_interpolate_q15.c#L44-L57) は 1.15×1.15→2.30、64-bit の 34.30 で累積、下位15 bit を捨てて **1.15 に飽和**。同じライブラリでも丸め・overflow は関数別。[実 FFT](https://github.com/Arm-software/CMSIS-DSP/blob/9f64ba31591e527c505951943b4b95b0eb2f834b/Include/dsp/transform_functions.h#L786-L853) は f64 と f32 が別シンボル。

### ESP-DSP

[radix-2 FFT](https://github.com/espressif/esp-dsp/blob/3c8ac0fdfec83740b783e200862c8d0c056de0ad/modules/fft/include/dsps_fft2r.h#L84-L115) は `fc32` ではデータ・twiddle が `float*`、`sc16` では両方 `int16_t*`。[biquad](https://github.com/espressif/esp-dsp/blob/3c8ac0fdfec83740b783e200862c8d0c056de0ad/modules/iir/include/dsps_biquad.h#L33-L49) は I/O・係数・2要素の履歴 `w` が f32。[多レート FIR の ANSI float 実装](https://github.com/espressif/esp-dsp/blob/3c8ac0fdfec83740b783e200862c8d0c056de0ad/modules/fir/float/dsps_firmr_f32_ansi.c#L14-L38) は f32 で積和。[s16 版](https://github.com/espressif/esp-dsp/blob/3c8ac0fdfec83740b783e200862c8d0c056de0ad/modules/fir/fixed/dsps_firmr_s16_ansi.c#L11-L44) は i32 に昇格して乗算、`long long` に累積、シフト後 i16 にキャストする。上記 CMSIS の Q15 FIR と同じ飽和規則とはいえない。

### Signalsmith DSP

[`BiquadStatic<Sample>`](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/filters.h#L45-L75) は設計用周波数・三角関数値を f64、保存係数・再帰状態を `Sample` にし、[ループの `y0`](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/filters.h#L242-L254) も `Sample`。[2倍 FIR のカーネル設計](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/rates.h#L20-L42) は f64、[up/down 両方向の和](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/rates.h#L115-L157) は `Sample`。[遅延バッファ](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/delay.h#L42-L61) は `vector<Sample>`、[線形補間](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/delay.h#L360-L371) は小数部も `Sample`。[`StereoMultiMixer`](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/mix.h#L157-L191) は f64 の位相から `Sample` の係数を作り、ダウンミックスは出力先に `+=` で累積する。[`FFT<V=double>`](https://github.com/Signalsmith-Audio/dsp/blob/ca390d28c41ea5108a528e2e81faa4088f2f8ac8/fft.h#L73-L83) は `complex<V>` の作業バッファを持つ。JUCE の固定 f32 FFT インターフェースとは異なる。

### iPlug2

[`IPlugConstants.h`](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/IPlugConstants.h#L26-L38) は未指定なら `sample=double`。[`ProcessBlock`](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/IPlugProcessor.h#L58-L75) は `sample**`、[ホスト接続面](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/IPlugProcessor.h#L270-L282) は両幅の `AttachBuffers` を持つ。[`IOscillator<T>`](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/Extras/Oscillator.h#L17-L54) の戻り値は `T` だが位相・増分・SR は f64。[`LogParamSmooth<T>::Process`](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/Extras/Smoothers.h#L17-L42) は履歴 `T` に f64 係数を直接掛ける。一方 [`ProcessBlock`](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/Extras/Smoothers.h#L61-L83) は係数をループ前に `T` へ変換する。`T=float` なら、同一クラスでも単発・ブロック版の式の精度が違う。[ホスト位置・PPQ](https://github.com/iPlug2/iPlug2/blob/7e8c8b90e7cc4f28aa7bf525703ee905760f93f0/IPlug/IPlugStructs.h#L580-L590) はともに f64。Csound の整数サンプル時計とは違う表現である。

## moondsp の比較で切り分けること

以下は上流の主張ではなく、比較から得られる検証上の示唆である。

- **係数設計・係数保存・再帰演算を別の条件にする。** Signalsmith の biquad は設計時だけを広げる例、SuperCollider の Lag は保持する履歴も広い例。係数生成を f64 にしただけでは、長時間の再帰における丸め方は同じにならない。
- **長いバッファと、その上を動く座標を分ける。** 遅延履歴 `T` と座標 f32 の DaisySP、信号 f32 と再生位置 f64 の SuperCollider、整数位置に切り捨てる mimium は異なる契約。保存容量、長時間の位相誤差、補間誤差は別々に比較できる。
- **境界変換を数え、広い積和と出力規則を分ける。** mimium のように往復で変換する実装と、JUCE のようにホストと精度を合わせる実装は異なる。固定小数では積和が広くても、最終結果が飽和か wrap かで挙動が変わる。型名だけから CPU コスト、音質、あるいは moondsp に適した既定値は結論できない。

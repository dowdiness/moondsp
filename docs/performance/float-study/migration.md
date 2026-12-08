# 移行計画・Issue案：公開型の切替前に反証する

以下はIssue本文として使える作業単位。GitHubへの登録・変更はしていない。[#458](https://github.com/dowdiness/moondsp/issues/458)を親にし、新しい「Float化ロードマップ」を重ねない。優先度はP0が着手条件、P1が本体、P2が利用側。番号はこの文書内の依存順。

| 優先・担当先 | Issue案と対象 | 依存・受け入れ条件 |
|---|---|---|
| 1 P0・#458 A | 数値契約と反例を凍結する。`dsp/context.mbt`, `buffer.mbt`, `graph/internal/model/graph_fold.mbt`, `.mbti`、本調査のPCMを基準にする | 依存なし。信号域、非有限値、narrow時の拒否、公開物理単位、時計の対象外をADRに記載。以下の試験と許容域を候補計時の前に固定 |
| 2 P0・[#443](https://github.com/dowdiness/moondsp/issues/443) / [#327](https://github.com/dowdiness/moondsp/issues/327) | `Oscillator::tick_waveform`, `PhaseStep::scale`, `SmoothingTime`, `ParamSmoother::tick`, `ParamRamp::tick`を実機で分離測定。Sapling `examples/knob_synth/dsp_bench_pico2h_backend` と ESP `examples/moondsp/bench` を再利用 | 1の範囲とfixtures。基板ごとにD・F・D位相・Q0.32位相を同じ波形式で比較し、その後にのみLUT/近似を比較。休止・glide・retune込み。4 PM声48 kHzの**総block最大70%以下**はstretch。未達も内訳とともに記録し、声数を推定で埋めない |
| 3 P1・#458 B/C | 履歴の保存と再帰の変更を分離する。`DelayLine`, `FractionalDelayLine`, `StereoReverb`のringだけ先行。`Biquad::update/tick`の係数・状態、`SamplePlayer::tick`のpositionは維持。ADSRの段設計変更はここに混ぜない | 1。整数delayのIR、fractionalの補間・因果性、長いtail、reset/copyを通す。一時的に必要な旧tick引数からの変換は4で消す。filter方式を変えるなら別の応答試験付き実験 |
| 4 P1・#458 C | 同じリリース単位で `AudioBuffer::{adopt,filled,get,set}`, `BufferView::get`, `DspContext::make_buffer`, `Mix::process`, pan/clip/gain/noise/osc/envのtick、`SamplePlayer`整数位置の不要なsample拡幅を変更。`graph/internal/runtime/{graph_buffer_ops,graph_compiled_node,graph_process,graph_state_transfer}.mbt`、staging crossfade、`VoicePool::process_with_send`, `GraphEngine::process`, `PatternScheduler::render_block`, Playerとrenderを追随 | 1・3。レーン/feedback tap/端数blockが同じ幅。foldは実行相当の値を使い、可変gain等は畳まない。`ArithSym::constant(Double)`等の**著作**引数は維持可能。`dsp/composed.mbt`の`range/lin_map`で計算する係数と信号の丸めを区別。静的直結とコンパイル結果の同じ入力・出力を比較。public interfaceに二重tick、精度引数、互換変換を残さない |
| 5 P1・#458 D | `browser`のPCM getter、`web/{scheduler-processor,graph-processor}.js`、`clap_engine`→`clap_host`→`clap_plugin/moondsp_clap.c`の型と外部レイアウト変換を合わせる。`render/render.mbt`とWAV/FLAC codecの間でのみ欲しい形式へ変換 | 4と協調してビルド可能な単位で取り込む。JS/wasm・C双方のシグネチャ検査、L/R非対称PCM、0/部分block、data32/64選択、オフラインPCM32/f64を含むroundtrip。既存Workletの非128処理方針を勝手に変えない。実host検証・割当監査がなければDAW-readyとしない |
| 6 P2・#327 / 消費側 | Saplingの依存revと `AudioBuffer` 使用箇所、ESP側submodule・`pcm`への書込を同じ版に合わせる。`render/convert/control`を分けて旧版と比較 | 2・4・5。real-timeのループ割当0、ヒープ/stack/flash、DMA underflow・完走・最大時間を実測。C ABIの配列寿命を確認。不利な性能・音質も記録。SDKやドライバ型をmoondspコアへ入れない |

**既存作業との境界。** [#393](https://github.com/dowdiness/moondsp/issues/393) の#394〜397は状態付き合成・共有・初期化・因果性を所有し、精度traitを追加する場所ではない。[PR #291](https://github.com/dowdiness/moondsp/pull/291) のsignal DSLを依存条件にしない。GraphDocument→AnalyzedGraph→compileの境界は[ADR-0010](../../decisions/0010-compiled-template-runtime-boundary.md)のまま。譜面上のControlの意味は[ADR-0020](../../decisions/0020-controls-as-signals.md)のまま。

[PR #451](https://github.com/dowdiness/moondsp/pull/451)（Ramp）、[#484](https://github.com/dowdiness/moondsp/pull/484)（PolyBLEP）、[#486](https://github.com/dowdiness/moondsp/pull/486)（fractional delay）、[#410](https://github.com/dowdiness/moondsp/pull/410)（graph PM）は実装済み。[#466](https://github.com/dowdiness/moondsp/pull/466) のSquare NaN、PhaseStepの域、store違いの状態コピーの回帰を保持する。openの[#490](https://github.com/dowdiness/moondsp/pull/490) は新primitiveのnative割当監査、[#492](https://github.com/dowdiness/moondsp/pull/492) はRationalの移動。マージ扱いせず、競合時は所有側の結果を取り込む。[#459](https://github.com/dowdiness/moondsp/issues/459)のQuintは時刻・イベント順序、Clang/RTSanは効果の調査。どちらも丸め誤差や基板締切の証明の代用にはならない。

## 出荷判定は誤差の種類ごとに決める

下記の数値は今後の合否**案**。聴覚限界でも達成済みの仕様でもない。サンプルレート22.05/44.1/48/96 kHz、block 1/64/128/256と最終短block、同じ入力列を異なる分割で実行する。DC・ゼロではSNRが定義できないので絶対誤差を使う。

| 対象 | 基準と候補の判定 |
|---|---|
| 単純な信号演算 | 正常範囲の乗算・和の結果は独立に丸めたbinary32値と一致。サンプルを1回格納するだけなら0.5 ULP以下。clip前に±1へ制限しない。極端な有限値、丸めで閾値をまたぐ値、NaN/Inf、負ゼロは意味による判定 |
| 発振・変調 | 音域20 Hz〜18 kHz（Nyquist未満）では周波数誤差0.1 cent未満を候補に、1時間の累積位相も報告。1 mHz LFOは10秒で0.01 turn進み、停止せず誤差0.0001 turn以下。coherent FFTでDCと基本波を除くRMS/基本波をTHD+Nとして帯域とFFT長を併記。Sineは短いcoherent区間で−100 dBc以下を候補、意図的倍音を含むSaw等に同じ値を課さない。位相のずれと波形自身の歪みを分離 |
| PolyBLEP・PM | `dsp/bandlimited_osc_test.mbt`の既存coherent周波数でnaiveに対するalias比改善>15 dBを維持。PMは側波帯の理論値・Nyquist超成分のfoldを含む参照と比較し、意図した側波帯をTHD扱いしない。全体SNRだけで微小spurを隠さない |
| フィルタ・残響 | 宣言動作域で二次分母のJury余裕が全て正、IR有限。LP/HP/BPの通過域は例として理想から0.1 dB以内、零点近傍はdB相対でなく絶対値。共振peak位置と幅も別に測る。Reverbは逆積分IRの−5〜−35 dB区間で基準との減衰時間差2%以内を候補。無入力で再成長しないこと。無音・subnormal・1e−30前後を分けてサイクル測定 |
| Ramp・ADSR・Smooth | 線形rampはN tick・終値厳密、retarget時も単調、正規化振幅なら理想線との最大差1e−6を候補にする。ADSRはretrigger前のlevelを保ちゼロ長stageを越える、早期着地や未終了を計数。smootherは理想指数の値と最大1 tick段差を比べる（最終値だけ不可） |
| Delay・sampler | 整数delayは非帰還ならサンプル/発音frame完全一致。fraction=0.5、両隣0/1の出力は0.5。極性と逆再生、最大長付近で分数の消失なし。feedbackでは繰返し番号ごとに理想振幅からの誤差、silenceまでのsample数を保存 |
| 合成・時刻 | 片チャネルのみのimpulse、voice steal、共有ノード、reset後、swap前後、feedbackの最初のsampleを照合。全イベントのidentity・順序・sample offsetは厳密一致。無音や相殺時はRMSとpeakをフルスケール基準で記録する |

`moon info`で意図した公開差分を確認し、CIは全ターゲットcheck/該当test、`scripts/check-{public-boundary,architecture-boundaries,browser-abi}.sh`、`scripts/check-native-render-allocations.py`、`scripts/check-render-allocations.sh`を使う。準備後・声数変更・glide/copy・無音tailを含め、負例（毎tick boxing、foldの最後だけ丸める、1 frameずれるclock）が実際に落ちることを確認。CPU時間の閾値を共有CIのwall clockに置かず、基板ログをリリース判定に添付する。

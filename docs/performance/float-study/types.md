# 決定表：出力の幅と、次のサンプルまで何を保存するか

2026-12-08の提案。F=Float、D=Double、I=整数。高は契約または反例から判断可能、中は代表例に根拠があるが実機・全域未確認、低は将来の設計仮説。検証欄は出荷条件であり、合格報告ではない。[基準版](https://github.com/dowdiness/moondsp/tree/7c7fcc048b4fba4728d2f048d88113ce71bf2ae8)。

| 処理・データ（現行の所有者） | 推奨型 | 根拠 | トレードオフ | 検証方法 | 確信度 |
|---|---|---|---|---|---|
| `AudioBuffer`, `BufferView` (`dsp/buffer.mbt`) | Fの単チャンネル配列、長さI | 128サンプルはnativeでpayload 1024→512 B。viewは同じ内容を読む | JSオブジェクトサイズ・ホスト借用は別 | adoptの双方向aliasとコピーの独立、非標準長 | 高 |
| Gain/Clip/Noise/2入力Mix | 信号・準備済みgain F、乱数生成器はUInt32 | 局所の振幅演算。seedは離散状態 | 丸め位置、オーバーフローとクリップは別。NaNを通すclipを保持 | 半ULP境界、±0、範囲外、seed一致、飽和前後 | 高 |
| 多数のVoice/Send合算 | レーンF、通常はF加算。広い和は測定で判断 | 正規化済み少数音源と大きく相殺する総和は異なる | F順次和では `1 + 2⁻²⁵ − 1` が0。D局所和なら残る。全レーンのD化は不要 | 同相クリップ、逆相、大小混在の1/2/4/8/最大voice、`fsum`と絶対誤差 | 中 |
| Panning (`pan.mbt`) | 位置D、ブロック利得をF、音声F | `pan_left_gain/right_gain` のsin/cosは準備時に一度。端は厳密に0/1 | 中央で二乗和の丸め | 両端正確、左右対称、二乗和1との差≤3×10⁻⁷ | 高 |
| Sine/Saw/Square/Triangle (`osc.mbt`) | tick出力F、折返し済み `PhaseStep` と位相Dを維持 | 微小stepは有界位相でも消える。Squareでは符号反転の1サンプル差が大きなpeakになる | D加算の実機費用。整数位相は周波数格子を作る | 負・ゼロ・境界±0.5、LFO、累積turn、周波数偏差。Squareは交差時刻も比較 | 高 |
| 帯域制限Saw/Square/Pulse (`bandlimited_osc.mbt`) | 出力F、位相・補正位置・幅の計算Dから開始 | `dt=abs(step)` の狭い区間の補正。端を丸めると補正サンプルを落とす | 全F残差も候補。任意のPMをBLEPだけで帯域制限できない | 既存coherent DFTのalias比、負step、幅1/50/99%、DC | 中 |
| FM/PM (`OscillatorFrom`, `tick_waveform`) | 変調レーンF、位相D、周波数入力DまたはFから局所拡張 | FMは積分、PMは読出時だけoffset。PM NaNは次の位相を壊さない | Float Hzの刻み・PMの深さで側波帯が変わる | 解析位相・Bessel側波帯、負周波数、自己PMとフィードバックtap | 中 |
| Wavetable（独立した現行oscなし） | 将来: table F、index I、fractionは有界、位相D/固定 | 配列位置を全域Fにしない | 補間の像成分は語長以外にも依存 | 表端のwrap、周波数sweep、最大spur | 低 |
| ADSR (`env.mbt`) | 出力F、現在のlevel・slope/時間D。有限段をI countdownにするなら別仕様 | 現行は残りsample数ではなくlevelで遷移。attack中にincrementが丸め落ちると抜けない | 秒→整数への単純なceilは再トリガ時やパラメータ変更時の意味を変える | ゼロ・端数段、途中releaseと再attack、微小sustain差、単調性・終了 | 高 |
| Biquad DF-II-T (`filter.mbt`) | I/O F、係数設計・格納・`z1/z2`と積和Dから開始 | [係数を丸めるだけの反例](poles.py)。高Qの極半径は1に近い | 少数のDと局所変換。Dでも全正のcutoffで正確とは限らない | Juryの3不等式、解析伝達関数、IRと減衰、非有限リセット | 高（係数）、中（状態） |
| State Variable Filter（専用実装なし） | 将来: I/O F、積分状態Dを対照にTPT等を試験 | 別実現形により低域の条件数が変わる。DF-IIの結果は移植不可 | 追加CPU・別の変調応答 | 高Q、急なcutoff変更、DCとNyquist付近の極・残留発振 | 低 |
| `DelayLine` | 履歴F、write/read I、feedbackを準備時にF化して安定域再確認 | 現行±0.99、読んでから書く。48 kHz×1秒のmonoは384000→192000 B | 繰返しで振幅誤差が蓄積。係数0.99のF近似は0.99より僅かに大きい | impulseの各反復と理想のべき乗、負feedback、reset/wrap | 高 |
| `FractionalDelayLine` | ring F、cursor I、遅延の整数部分I＋有界fraction（分離までD） | 16777216付近に0.5 sampleを表すにはFでは足りない | 線形補間は0.5サンプルでNyquistに零点。高域落ちは丸めではない | 0/0.5/1/最大、未書込境界、振幅と位相を2-tap応答と比較 | 高 |
| `StereoReverb` (`reverb.mbt`) | comb/allpass履歴F、index I、T60設計D、damping再帰はまずD比較 | 各ch 8 comb/4 allpass、現行`reverb_flush`は絶対値1e−30未満をゼロにする | F書込毎の量子化はD積和でも戻せない。FTZとは異なる | T60 0.2/20秒、damping両端、IRのエネルギー傾斜・最終無音と処理時間 | 中 |
| Chorus（専用effectなし） | 将来: 既存fractional delayとLFOを組み合わせる | modulationは時間軸を変える。滑らかなdelayが必要 | 滑らかな振幅のみでは位相飛びを検出できない | 低速LFO・delay跨ぎのスペクトルとクリック | 低 |
| `ParamSmoother[T]` | `keep`および精密なドメインのcurrent/targetはD、出力レーンF | 非進行時はtargetへ飛ぶため、単なる「永久停止」ではなく早期着地になる | keepが1に丸まると大きな最終段差。全型に同じepsilonを入れない | 遅いglideの単調性、最大step、到達日数と誤差軌跡 | 高 |
| `ParamRamp[T]` | `left,length` Int32を保持、補間重みD | 現行は最後のtickでtargetを代入。Fでは大きなleftに対し `(N-1)/N` が1になる | 最終値だけ検査しても途中の階段を見逃す。D除算のcostは別測定 | 0/1/長いN、retarget、N tick目の厳密着地、軌跡 | 高 |
| `SamplePlayer`/`SampleStore` | PCMは既にF、出力F、position/rate/slice D、whole/index I | 48 kHzで2²⁴ framesは349.53秒。ここでFは+1でも前進しない場合がある。半サンプルはさらに早く消える | 低速・逆再生を優先。2個のサンプルの差がFでoverflowしうるので補間は域を試験してから狭める | 2²³±1、2²⁴±1、±0.25倍、最終slice、store間copy禁止 | 高 |
| `VoicePool`/`GraphEngine` | buffer/feedback tap F、handle・lane・generationは整数、物理param D | `GraphProgram`はtopology、各instanceは独立した履歴。VoiceHandleはInt64にpack | 丸めによるfold・swap時の不一致。ステレオをinterleaveする必要なし | fold対runtime、feedback対block、swap/copy/voice stealing、無割当 | 高 |
| `PatternScheduler`/`Transport` | scratch音声のみF、clock/ticks/sampleはInt64、拍はRational、tempoはmilli-BPM Int64 | 量子化された時間は別のsampleに発火する。`Clock`が範囲外を検出する | JSへ渡すD観測値は厳密時計そのものではない | 異なるblock分割で同じoffsetと順序、tempo境界、overflow | 高 |
| Codec/host境界 | Float32 PCMはF、PCM整数は元幅、f64オフライン交換はD | 32-bit整数やf64ファイルを一度Fにするとlossless往復不可 | 変換・コピーは境界が負担。FFIの型一致だけでは借用不可 | WAV全formatのroundtrip、チャネル順、寿命・再利用 | 高 |

Q0.32位相の加算はmod 2³²で定義できる。48 kHzの最小非零stepは0.000011176 Hz、最近傍量子化なら絶対周波数誤差は最大0.000005588 Hz。ただしstepを毎sample同じ方向へ丸めるので積分誤差は消えず、負周波数の符号処理と元の `[-0.5,0.5)` へのfoldも必要。周波数比や移調を生のUIntに対して乗算しない。位相を固定小数点にすることと、音声をQ15にして飽和・スケーリングを各ノードへ導入することは別の判断である。

///|
/// What a compiled node runs, with the state it keeps; the only place that
/// pairs a node kind with its runtime state.
priv enum NodeRuntime {
  Constant
  Oscillator(Oscillator)
  Noise(Noise)
  Adsr(EnvelopeControl)
  Biquad(Biquad)
  Delay(DelayLine)
  Gain
  Mul
  Mix
  Clip
  Output
  Pan
  StereoGain
  StereoClip
  StereoBiquad(Biquad, Biquad)
  StereoDelay(DelayLine, DelayLine)
  StereoMixDown
  StereoOutput
  SamplePlayer(@dsp.SamplePlayer)
}

///|
fn make_node_runtime(
  node : @model.DspNode,
  samples : @dsp.SampleStore,
) -> NodeRuntime {
  match node.kind() {
    Constant => NodeRuntime::Constant
    Oscillator => NodeRuntime::Oscillator(Oscillator())
    Noise => NodeRuntime::Noise(Noise(node.seed()))
    Adsr =>
      NodeRuntime::Adsr({
        state: Adsr(
          attack_ms=node.value0(),
          decay_ms=node.value1(),
          sustain=node.value2(),
          release_ms=node.value3(),
        ),
        gate: PreparedGate::None,
      })
    Biquad => NodeRuntime::Biquad(Biquad())
    Delay =>
      NodeRuntime::Delay(
        DelayLine(
          node.delay_max_samples(),
          delay_samples=node.delay_samples(),
          feedback=node.value0(),
        ),
      )
    Gain => NodeRuntime::Gain
    Mul => NodeRuntime::Mul
    Mix => NodeRuntime::Mix
    Clip => NodeRuntime::Clip
    Output => NodeRuntime::Output
    Pan => NodeRuntime::Pan
    StereoGain => NodeRuntime::StereoGain
    StereoClip => NodeRuntime::StereoClip
    StereoBiquad => NodeRuntime::StereoBiquad(Biquad(), Biquad())
    StereoDelay =>
      NodeRuntime::StereoDelay(
        DelayLine(
          node.delay_max_samples(),
          delay_samples=node.delay_samples(),
          feedback=node.value0(),
        ),
        DelayLine(
          node.delay_max_samples(),
          delay_samples=node.delay_samples(),
          feedback=node.value0(),
        ),
      )
    StereoMixDown => NodeRuntime::StereoMixDown
    StereoOutput => NodeRuntime::StereoOutput
    SamplePlayer => NodeRuntime::SamplePlayer(@dsp.SamplePlayer(samples))
  }
}

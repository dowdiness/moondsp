///|
/// How loud what a short noise leaves behind is, against the noise, from `from` seconds on.
fn left_after(
  from : Double,
  process : (@dsp.StereoBuffer, @dsp.StereoBuffer) -> Unit raise,
) -> Double raise {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(8000.0),
    block_size=80,
  )
  let input = context.make_stereo_buffer()
  let output = context.make_stereo_buffer()
  @dsp.Noise(7).fill(input.left.mut_view())
  let mut most = 0.0
  // A block is 10 ms.
  for block in 0..<((from * 100.0).ceil().to_int() + 200) {
    process(input, output)
    if block >= (from * 100.0).ceil().to_int() + 1 {
      for i in 0..<80 {
        most = most
          .max(output.left.get(i).to_double().abs())
          .max(output.right.get(i).to_double().abs())
      }
    }
    input.left.fill(0.0)
  }
  most
}

///|
/// 75 dB.
const NOTHING : Double = 0.000178

///|
test "the reverb and the delay are over after their tails, and not much earlier" {
  let rate = @dsp.SampleRate(8000.0)
  for decay in [0.5, 2.0] {
    let room = () => @dsp.StereoReverb(rate, decay_seconds=decay, damping=0.0)
    let left = share => {
      let reverb = room()
      left_after(share * reverb.tail(), (input, output) => {
        reverb.process(input=input.view(), output=output.mut_view())
      })
    }
    assert_true(left(1.0) < NOTHING)
    assert_true(left(0.5) > NOTHING)
  }
  for feedback in [0.0, 0.5, 0.9] {
    let left = share => {
      let delay = @dsp.StereoDelay(
        rate,
        config=StereoDelayConfig(
          left_beats=0.3,
          right_beats=0.5,
          feedback~,
          damping=0.0,
        ),
      )
      left_after(share * delay.tail(), (input, output) => {
        delay.process(input=input.view(), output=output.mut_view())
      })
    }
    assert_true(left(1.0) < NOTHING)
    assert_true(left(0.5) > NOTHING)
  }
}

///|
test "a duck is over after its tail, and not much earlier" {
  let level_after = share => {
    let envelope = @dsp.DuckEnvelope(
      @dsp.SampleRate(8000.0),
      release_seconds=0.16,
    )
    envelope.trigger()
    let samples = (share * envelope.tail() * 8000.0).ceil().to_int()
    let block = @dsp.AudioBuffer::filled(samples + 1)
    envelope.fill(block.mut_view())
    block.get(samples).to_double()
  }
  assert_true(level_after(1.0) < NOTHING)
  assert_true(level_after(0.9) > NOTHING)
}

///|
test "a master that compresses nothing hears no past" {
  let master = @dsp.MasterDynamics(@dsp.SampleRate(8000.0))
  assert_eq(master.tail(), 0.0)
}

///|
test "fast_exp2_f and semitones_to_ratio_f match math.pow within 0.001 cents" {
  for st in -24..<=24 {
    let s = st.to_double()
    let expected = @math.pow(2.0, s / 12.0)
    let got = @dsp.semitones_to_ratio_f(Float::from_double(s)).to_double()
    let cents_err = (1200.0 * @math.log2(got / expected)).abs()
    assert_true(cents_err < 0.001, msg="st=\{st} err=\{cents_err} cents")
  }
  assert_true(
    @dsp.fast_exp2_f(Float::from_double(@double.not_a_number)).is_nan(),
  )
}

///|
test "vibrato depth == 0 is exact unity" {
  let sr = try! @dsp.SampleRate(48000.0)
  let vib = @dsp.Vibrato(rate_hz=5.5, depth_semitones=0.0, sample_rate=sr)
  assert_true(vib.is_unity())
  let out = @dsp.AudioBuffer::filled(16, init=0.0)
  vib.fill_ratio(out)
  for i in 0..<16 {
    assert_eq(out.get(i), 1.0)
  }
}

///|
test "vibrato reaches 2^(+-depth/12) peaks and resets phase" {
  let sr = try! @dsp.SampleRate(48000.0)
  let vib = @dsp.Vibrato(rate_hz=10.0, depth_semitones=2.0, sample_rate=sr)
  assert_false(vib.is_unity())
  let mut min_r = 10.0
  let mut max_r = 0.0
  for _ in 0..<4800 {
    let r = vib.tick_ratio().to_double()
    if r < min_r {
      min_r = r
    }
    if r > max_r {
      max_r = r
    }
  }
  let want_max = @math.pow(2.0, 2.0 / 12.0)
  let want_min = @math.pow(2.0, -2.0 / 12.0)
  assert_true((max_r - want_max).abs() < 1.0e-4)
  assert_true((min_r - want_min).abs() < 1.0e-4)

  // Reset returns phase to 0 (sin(0) = 0 -> ratio = 1.0).
  vib.reset()
  assert_eq(vib.tick_ratio(), 1.0)
}

///|
test "sample_player fill pitch_mod scales playback rate in stereo and reverse" {
  let store = try! @dsp.SampleStore(
    max_entries=2,
    max_frames=FrameCount(32),
    capacity=ScalarCount(128),
  )
  // Stereo interleaved: L = frame / 32, R = -frame / 32
  let pcm = FixedArray::makei(64, idx => {
    let frame = idx / 2
    let v = frame.to_double() / 32.0
    Float::from_double(if idx % 2 == 0 { v } else { -v })
  })
  assert_eq(
    store.register(
      layout=Stereo,
      id=0,
      pcm,
      root_pitch=@pitch.RootPitch::assume_valid(60.0),
    ),
    None,
  )
  let p_fwd = @dsp.SamplePlayer(store)
  let out_fwd = @dsp.StereoBuffer::filled(8)
  let ratio_2x = @dsp.AudioBuffer::filled(8, init=2.0)
  let num = @dsp.SampleNumber::assume_valid(0)
  let layout = p_fwd.fill(
    out_fwd,
    number=num,
    pitch=60.0,
    speed=1.0,
    pitch_mod=ratio_2x,
  )
  assert_eq(layout, @dsp.PcmLayout::Stereo)
  // Frame 0 -> pos 0, Frame 1 -> pos 2, Frame 2 -> pos 4
  assert_true((out_fwd.left.get(1).to_double() - 2.0 / 32.0).abs() < 1.0e-6)
  assert_true((out_fwd.right.get(1).to_double() + 2.0 / 32.0).abs() < 1.0e-6)
  assert_true((out_fwd.left.get(2).to_double() - 4.0 / 32.0).abs() < 1.0e-6)

  // Reverse playback with ratio 2.0 starts at frame 31, then 29
  let p_rev = @dsp.SamplePlayer(store)
  let out_rev = @dsp.StereoBuffer::filled(4)
  ignore(
    p_rev.fill(out_rev, number=num, pitch=60.0, speed=-1.0, pitch_mod=ratio_2x),
  )
  assert_true((out_rev.left.get(0).to_double() - 31.0 / 32.0).abs() < 1.0e-6)
  assert_true((out_rev.left.get(1).to_double() - 29.0 / 32.0).abs() < 1.0e-6)
}

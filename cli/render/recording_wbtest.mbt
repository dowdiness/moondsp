///|
/// Mono, or stereo with nothing on the right: `level` for each window in turn,
/// and then `rest` more frames of the last one.
fn steps(
  levels : Array[Float],
  rest~ : Int32 = 0,
  layout~ : @moondsp.PcmLayout = Mono,
) -> Profile {
  let frames = levels.length() * LOUD_WINDOW + rest
  let width = layout.width()
  let values = FixedArray::makei(frames * width, i => {
    if i % width == 0 {
      levels[(i / width / LOUD_WINDOW).min(levels.length() - 1)]
    } else {
      0.0
    }
  })
  PCM::measure({ values, layout, })
}

///|
test "the loud part goes from the first to the last window within 20 dB" {
  let quiet : Array[Float] = [0.0, 0.0499, 0.5, 0.0, 0.051, 0.0499, 0.0, 0.0]
  // 0.0499 is 20.02 dB below 0.5, and 0.051 is 19.8 dB below it.
  assert_eq(steps(quiet), {
    frames: 3840,
    peak: 0.5,
    loud_from: 960,
    loud_until: 2400,
  })
  // Two of eight windows before it, and three after it.
  assert_eq(
    steps(quiet).to_text(),
    "0.080 s, loud from 0.25 to 0.63 (0.030 s), peak -6.0 dB",
  )
  // The other channel is as quiet in every window, so nothing moves.
  assert_eq(steps(quiet, layout=Stereo), steps(quiet))
}

///|
test "a last window is measured over the frames it has" {
  assert_eq(steps([0.0, 0.5], rest=10), {
    frames: 970,
    peak: 0.5,
    loud_from: 480,
    loud_until: 970,
  })
  assert_eq(
    steps([0.5]).to_text(),
    "0.010 s, loud from 0 to 1 (0.010 s), peak -6.0 dB",
  )
}

///|
test "a sample that nobody hears has no loud part" {
  assert_eq(steps(Array::make(500, 0.0)).to_text(), "5.0 s, silent")
}

///|
test "seconds are as long as people say them" {
  inspect(
    [48, 4700, 4800, 47700, 47800, 477000, 478000, 1440000]
    .map(short_seconds)
    .join(", "),
    content="0.001 s, 0.098 s, 0.10 s, 0.99 s, 1.0 s, 9.9 s, 10 s, 30 s",
  )
}

///|
test "a sample that cannot be read is listed with the others" {
  let catalog = @palette.Catalog::standard().add_sample(
    "air",
    root=@moondsp.RootPitch(69.0),
  )
  guard! catalog.samples() is [ping, .., air]
  inspect(
    sample_lines("Samples.", [
      (ping, Ok(steps([0.5]))),
      (air, Err("cannot read sample 'air'")),
    ])[3:].join("\n"),
    content=(
      #|  ping  decaying sine ping  0.010 s, loud from 0 to 1 (0.010 s), peak -6.0 dB
      #|  air   recorded at A4      cannot read sample 'air'
    ),
  )
}

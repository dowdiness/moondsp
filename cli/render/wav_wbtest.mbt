///|
fn normalized(
  samples : ArrayView[Float],
  target : Double,
) -> Array[Double] raise {
  let sound = Sound(samples, None)
  let wav = @wav.decode(sound.encode_wav(gain=PeakTarget(target).gain(sound)))
  wav.samples().iter().collect()
}

///|
test "normalization applies one gain across both stereo channels" {
  let samples : Array[Float] = [0.125, -0.25, -0.0625, 0.125]
  assert_eq(normalized(samples, 0.0), [0.5, -1.0, -0.25, 0.5])
  assert_eq(normalized(samples, -18.06179973983887), [
    0.0625, -0.125, -0.03125, 0.0625,
  ])
}

///|
test "silence can be written, but not normalized" {
  for samples in ([[], [0.0, -0.0]] : Array[Array[Float]]) {
    let wav = @wav.decode(Sound(samples, None).encode_wav())
    assert_eq(wav.samples().iter().collect(), samples.map(Float::to_double))
    assert_eq(wav.channels(), 2)
    try normalized(samples, -1.0) catch {
      NoNormalizablePeak => ()
      error => raise error
    } noraise {
      _ => fail("normalized silence")
    }
  }
}

///|
test "a sample that is not finite is never written" {
  let finite : Array[Float] = [0.0, 0.5]
  for sample in [Float::from_double(0.0 / 0.0), Float::from_double(1.0 / 0.0)] {
    for other in finite {
      for
        run in (
          [
            () => ignore(normalized([other, sample], -1.0)),
            () => ignore(Sound([other, sample], None).encode_wav()),
          ] : Array[() -> Unit raise]) {
        try run() catch {
          NoNormalizablePeak
          | AboveFullScale(_)
          | Unencodable(NonFiniteSample(..)) => ()
          error => raise error
        } noraise {
          _ => fail("wrote \{sample}")
        }
      }
    }
  }
}

///|
test "a sound above full scale is refused by how far it is over, and one at it is not" {
  let full = @wav.decode(Sound([1.0, -1.0], None).encode_wav())
  assert_eq(full.samples().iter().collect(), [32767.0 / 32768.0, -1.0])
  try Sound([0.0, -2.0], None).encode_wav() catch {
    AboveFullScale(over) => assert_true((over - 6.0206).abs() < 1.0e-4)
    error => raise error
  } noraise {
    _ => fail("clipped the sound")
  }
  // One step of a Float above it is a clipped sample in the report as well.
  let over = Float::from_double(1.0 + 1.2e-7)
  assert_eq(Sound([over, 0.0], None).clipped, 1)
  try Sound([over, 0.0], None).encode_wav() catch {
    AboveFullScale(_) => ()
    error => raise error
  } noraise {
    _ => fail("clipped the sound")
  }
  // Too loud to write as it is, but not when it is normalized.
  assert_eq(normalized([1.5, -2.0], 0.0), [0.75, -1.0])
}

///|
test "a peak target is from the quietest step to full scale" {
  assert_eq(normalized([0.0, 0.5], -90.0), [0.0, 1.0 / 32768.0])
  for db in [-90.1, 0.1, 0.0 / 0.0, -1.0 / 0.0] {
    try PeakTarget(db) catch {
      PeakTargetOutOfRange => ()
    } noraise {
      _ => fail("accepted \{db}")
    }
  }
}

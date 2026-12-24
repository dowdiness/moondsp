///|
fn encode_normalized_wav(
  samples : ArrayView[Float],
  target_dbfs : Double,
) -> EncodedWav raise {
  encode_stereo_wav(
    samples,
    Stats::analyze(samples, onsets=0).level.peak,
    Some(PeakTarget(target_dbfs)),
  )
}

///|
test "export normalization applies one gain across both stereo channels" {
  let samples : Array[Float] = [0.125, -0.25, -0.0625, 0.125]
  let cases : Array[(Double, Array[Double])] = [
    (0.0, [0.5, -1.0, -0.25, 0.5]),
    (-18.06179973983887, [0.0625, -0.125, -0.03125, 0.0625]),
  ]
  for (target_dbfs, expected) in cases {
    let encoded = encode_normalized_wav(samples[:], target_dbfs)
    let decoded = @wav.decode(encoded.bytes)
    assert_eq(decoded.channels(), 2)
    assert_eq(decoded.frame_count(), 2)
    assert_eq(decoded.samples().iter().collect(), expected)
  }
}

///|
test "normalizing a nonzero Float32 subnormal does not overflow the gain" {
  let tiny = Float::from_double(1.0e-40)
  let encoded = encode_normalized_wav([tiny, -tiny], 0.0)
  assert_eq(@wav.decode(encoded.bytes).samples().iter().collect(), [1.0, -1.0])
}

///|
test "report distinguishes requested peak from the Float32 peak written" {
  let encoded = encode_normalized_wav([0.0, 0.5], -900.0)
  let written = @wav.decode(encoded.bytes).samples()[1]
  guard encoded.normalization is Some(normalization) &&
    normalization.to_json()
    is {
      "target_dbfs": Number(target_dbfs, ..),
      "peak_dbfs": Number(peak_dbfs, ..),
      "gain_db": Number(gain_db, ..),
      ..
    } else {
    fail("expected export-only normalization facts")
  }
  assert_eq(target_dbfs, -900.0)
  assert_true(peak_dbfs > -898.0 && peak_dbfs < -896.0)
  assert_true(
    (@math.pow(10.0, peak_dbfs / 20.0) / written - 1.0).abs() < 1.0e-12,
  )
  assert_true(
    (0.5 * @math.pow(10.0, gain_db / 20.0) / written - 1.0).abs() < 1.0e-12,
  )
}

///|
test "silent and empty PCM can be exported only without a normalization target" {
  let cases : Array[Array[Float]] = [[], [0.0, -0.0]]
  for samples in cases {
    let original = @wav.decode(encode_stereo_wav(samples[:], 0.0, None).bytes)
    assert_eq(
      original.samples().iter().collect(),
      samples.map(Float::to_double),
    )
    try encode_normalized_wav(samples[:], -1.0) catch {
      NoNormalizablePeak => ()
      _ => fail("expected the missing peak to be reported")
    } noraise {
      _ => fail("expected silent PCM to be refused for normalization")
    }
  }
}

///|
test "WAV normalization rejects nonfinite PCM" {
  let finite : Array[Float] = [0.0, 0.5]
  for sample in [Float::from_double(0.0 / 0.0), Float::from_double(1.0 / 0.0)] {
    for other in finite {
      try encode_normalized_wav([other, sample], -1.0) catch {
        NoNormalizablePeak | Unencodable(NonFiniteSample(..)) => ()
        _ => fail("expected a nonfinite sample or unusable peak error")
      } noraise {
        _ => fail("expected a nonfinite render to be refused")
      }
    }
  }
}

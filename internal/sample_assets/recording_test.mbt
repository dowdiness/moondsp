///|
fn raised(f : () -> Unit raise) -> Error? {
  try {
    f()
    None
  } catch {
    error => Some(error)
  }
}

///|
fn wav_bytes(
  samples : ArrayView[Double],
  hz~ : Int32 = 48000,
  channels~ : Int32 = 1,
) -> Bytes raise @wav.WavError {
  @wav.encode(format=IeeeF64, sample_rate=hz, channels~, samples~)
}

///|
test "recordings preserve gain and stereo polarity, and load at the catalog pitch" {
  let name = @sound.SampleName::parse("breath").unwrap()
  let root = @sound.RootPitch::from_midi(69.0).unwrap()
  guard @sound.Catalog::standard().add(name~, root~) is Ok(bank) else {
    fail("could not add breath")
  }
  let breath = bank.resolve("breath").unwrap()
  let store = try! @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(4),
    capacity=ScalarCount(8),
  )
  let rate = @moondsp.SampleRate(48000.0)
  let wav = wav_bytes(
    [0.5, -0.25, -0.25, 0.25, 1.5, 1.0, -0.5, -0.5],
    channels=2,
  )
  @sample_assets.prepare_recording(wav, rate).register(store, breath, rate)
  let number = @moondsp.SampleNumber::assume_valid(breath.number().to_double())
  fn read(pitch : Double, count : Int32) -> Array[Double] {
    let player = @moondsp.SamplePlayer(store)
    let block = @moondsp.StereoBuffer::filled(count)
    ignore(player.fill(block, number~, pitch~, speed=1.0))
    Array::makei(count, i => block.left()[i].to_double())
  }
  assert_eq(read(69.0, 5), [0.125, 0.0, 1.25, -0.5, 0.0])
  assert_eq(read(81.0, 3), [0.125, 1.25, 0.0])
  // Failing to fit after conversion must leave the first waveform intact.
  let longer = wav_bytes([0.25, 0.5, 0.25], hz=24000)
  assert_true(
    raised(() => {
      @sample_assets.prepare_recording(longer, rate).register(
        store, breath, rate,
      )
    })
    is Some(@sounds.SampleRefused::Limit(_, Length)),
  )
  assert_eq(read(69.0, 2), [0.125, 0.0])
}

///|
test "stereo FLAC averages at original gain, including the resampled edges" {
  // One ffmpeg CONSTANT frame, left +0.5, right -0.25. STREAMINFO has
  // unknown sample count and no MD5; unrelated metadata was removed.
  let bytes = b"fLaC\x80\x00\x00\x22\x00\x10\x00\x10\x00\x00\x00\x00\x00\x00\x0b\xb8\x02\xf0" +
    Bytes::make(20, 0) +
    b"\xff\xf8j\x18\x00\x0f\xa8\x01\x00\x05\x01\x00\x0f\x96P"
  let mono = @sample_assets.prepare_recording(
    bytes,
    @moondsp.SampleRate(44100.0),
  ).samples()
  assert_eq(mono.length(), 15)
  for x in mono {
    assert_eq(x.to_double(), 0.125)
  }
}

///|
test "fractional upsampling retains pitch and downsampling rejects aliases" {
  for pair in [(44100, 48000), (96000, 44100)] {
    let (source, target) = pair
    for frequency in [1000.0, 18000.0, 30000.0] {
      if frequency >= source.to_double() / 2.0 {
        continue
      }
      fn tone(i : Int32, rate : Int32) -> Double {
        0.25 *
        @math.sin(2.0 * @math.PI * frequency * i.to_double() / rate.to_double())
      }
      let values = Array::makei(source / 10, i => tone(i, source))
      let mono = @sample_assets.prepare_recording(
        wav_bytes(values, hz=source),
        @moondsp.SampleRate(target.to_double()),
      ).samples()
      assert_eq(mono.length(), target / 10)
      // Compare the steady state, away from the truncated kernels at the ends.
      let mut peak_error = 0.0
      for i in 64..<(mono.length() - 64) {
        let expected = if frequency > target.to_double() / 2.0 {
          0.0
        } else {
          tone(i, target)
        }
        peak_error = peak_error.max((mono[i].to_double() - expected).abs())
      }
      assert_true(peak_error < 0.00005)
    }
  }
}

///|
test "reject bad bytes, empty audio, channel, size and numeric overflow" {
  let rate = @moondsp.SampleRate(48000.0)
  let nan = wav_bytes([0.0])
  let nonfinite = Bytes::makei(nan.length(), i => {
    if i < nan.length() - 8 {
      nan[i]
    } else {
      0xff
    }
  })
  for
    bytes in [
      b"bad",
      wav_bytes([]),
      wav_bytes([0.0, 0.0, 0.0], channels=3),
      wav_bytes([1.0e300]),
      nonfinite,
      wav_bytes(Array::make(200, 0.0), hz=1),
      Bytes::make(33_554_433, 0),
    ] {
    let refused = raised(() => {
      ignore(@sample_assets.prepare_recording(bytes, rate))
    })
    guard refused
      is Some(@sample_assets.RecordingError::InvalidRecording(_) as error) else {
      fail("accepted bad recording")
    }
    assert_true("\{error}".length() > 0)
  }
  assert_true(
    raised(() => ignore(@sample_assets.prepare_recording(b"fLaC", rate)))
    is Some(@sample_assets.RecordingError::InvalidFlac(Truncated(_))),
  )
}

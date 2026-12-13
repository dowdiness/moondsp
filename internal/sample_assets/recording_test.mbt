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
  let (pcm, layout) = @sample_assets.prepare_pcm(wav, rate, channels=Mono)
  @sounds.register_pcm(store, breath, pcm, layout~)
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
      let (pcm, layout) = @sample_assets.prepare_pcm(longer, rate)
      @sounds.register_pcm(store, breath, pcm, layout~)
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
  let (mono, _) = @sample_assets.prepare_pcm(
    bytes,
    @moondsp.SampleRate(44100.0),
    channels=Mono,
  )
  assert_eq(mono.length(), 15)
  for x in mono {
    assert_eq(x.to_double(), 0.125)
  }
}

///|
test "preserve resamples both WAV lanes on the mono timeline without crossfeed" {
  let left = Array::make(441, 0.0)
  let right = Array::make(441, 0.0)
  left[147] = 0.5
  right[294] = -0.25
  let pairs = Array::makei(882, i => {
    if i % 2 == 0 {
      left[i / 2]
    } else {
      right[i / 2]
    }
  })
  let wav = wav_bytes(pairs, hz=44100, channels=2)
  for hz in [44100, 48000] {
    let rate = @moondsp.SampleRate(hz.to_double())
    let (pcm, layout) = @sample_assets.prepare_pcm(wav, rate)
    assert_true(layout is Stereo)
    assert_eq(pcm.length(), hz / 100 * 2)
    for lane, values in [left, right] {
      let (mono, layout) = @sample_assets.prepare_pcm(
        wav_bytes(values, hz=44100),
        rate,
        channels=Preserve,
      )
      assert_true(layout is Mono)
      for i, value in mono {
        assert_eq(pcm[i * 2 + lane], value)
      }
    }
  }
}

///|
test "preserve stereo FLAC converts 44100 to 48000 in complete frames" {
  // ffmpeg CONSTANT frame, as above, encoded at 44100 Hz.
  let bytes = b"fLaC\x80\x00\x00\x22\x00\x10\x00\x10\x00\x00\x00\x00\x00\x00\x0a\xc4\x42\xf0" +
    Bytes::make(20, 0) +
    b"\xff\xf8\x69\x18\x00\x0f\x92\x01\x00\x05\x01\x00\x0f\x90\x30"
  let (pcm, layout) = @sample_assets.prepare_pcm(
    bytes,
    @moondsp.SampleRate(48000.0),
    channels=Preserve,
  )
  assert_true(layout is Stereo)
  assert_eq(pcm.length(), 34)
  for i in 0..<17 {
    assert_eq(pcm[i * 2], 0.5F)
    assert_eq(pcm[i * 2 + 1], -0.25F)
  }
}

///|
test "host limit checks rounded destination frames before Float conversion" {
  let rate = @moondsp.SampleRate(48000.0)
  // Five decoded frames round to three stereo frames, not six frames.
  let wav = wav_bytes(Array::make(10, 0.25), channels=2, hz=96000)
  let max_frames = @moondsp.FrameCount(3)
  let (stereo, _) = @sample_assets.prepare_pcm(wav, rate, max_frames~)
  assert_eq(stereo.length(), 6)
  // The finite Double would overflow a Float. Refuse the four-frame result
  // before materializing even the two input frames, for either policy.
  let large = wav_bytes([1.0e300, 0.0, 0.0, 0.0], channels=2, hz=24000)
  for channels in [@sample_assets.Preserve, Mono] {
    assert_true(
      raised(() => {
        ignore(@sample_assets.prepare_pcm(large, rate, channels~, max_frames~))
      })
      is Some(@sample_assets.RecordingError::TooManyFrames(3)),
    )
  }
}

///|
test "preserve refuses unsupported layouts and counts converted scalars, not frames" {
  let rate = @moondsp.SampleRate(48000.0)
  for
    bytes in [
      wav_bytes([0.0, 0.0, 0.0], channels=3),
      wav_bytes([0.0, 1.0e300], channels=2),
      // 4,800,000 frames fit the mono budget, but not stereo.
      wav_bytes(Array::make(200, 0.0), hz=1, channels=2),
    ] {
    assert_true(
      raised(() => {
        ignore(@sample_assets.prepare_pcm(bytes, rate, channels=Preserve))
      })
      is Some(@sample_assets.RecordingError::InvalidRecording(_)),
    )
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
      let (mono, _) = @sample_assets.prepare_pcm(
        wav_bytes(values, hz=source),
        @moondsp.SampleRate(target.to_double()),
      )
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
    let refused = raised(() => ignore(@sample_assets.prepare_pcm(bytes, rate)))
    guard refused
      is Some(@sample_assets.RecordingError::InvalidRecording(_) as error) else {
      fail("accepted bad recording")
    }
    assert_true("\{error}".length() > 0)
  }
  assert_true(
    raised(() => ignore(@sample_assets.prepare_pcm(b"fLaC", rate)))
    is Some(@sample_assets.RecordingError::InvalidFlac(Truncated(_))),
  )
}

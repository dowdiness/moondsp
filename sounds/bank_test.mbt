///|
fn slot_of(sound : @sound.Sound) -> Int32 {
  match sound.source {
    Instrument(slot~, ..) | Sample(slot~, ..) => slot
  }
}

///|
fn bank_store(capacity~ : Int32 = 400000) -> @moondsp.SampleStore {
  try! @moondsp.SampleStore(
    max_entries=@sound.Catalog::standard().samples().length(),
    max_frames=FrameCount(150000),
    capacity=ScalarCount(capacity),
  )
}

///|
fn rate_of(raw : Int32) -> Double {
  (8000 + (raw % 88001).abs()).to_double()
}

///|
fn sample(name : String) -> @sound.Sound {
  @sound.Catalog::standard().find(name[:]).unwrap()
}

///|
fn generated() -> Array[@sound.Sound] {
  [
    for s in @sound.Catalog::standard().samples() if s.source
    is Sample(waveform=Generated(_), ..) => s
  ]
}

///|
fn read(
  store : @moondsp.SampleStore,
  sample : @sound.Sound,
  count : Int32,
) -> Array[Double] {
  let reader = @moondsp.SamplePlayer(store)
  let block = @moondsp.StereoBuffer::filled(count)
  ignore(
    reader.fill(
      block,
      number=@moondsp.SampleNumber::assume_valid(slot_of(sample).to_double()),
      pitch=sample.root.midi(),
      speed=1.0,
    ),
  )
  Array::makei(count, i => block.left()[i].to_double())
}

///|
fn generated_store(hz : Double) -> @moondsp.SampleStore raise {
  let store = bank_store()
  @sounds.load_generated(store, @moondsp.SampleRate(hz))
  store
}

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
test "the generated samples are ping and burst" {
  assert_eq(generated().map(s => s.name()), ["ping", "burst"])
}

///|
test "prop: ping is a 1.5 s, 440 Hz tone fading in from silence and out at 4 per second" {
  @qc.quick_check_fn_error(
    (raw : Int32) => {
      let hz = rate_of(raw)
      let length = (hz * 1.5).round().to_int()
      let ping = read(generated_store(hz), sample("ping"), length + 1)
      let mut rises = 0
      for i in 1..<hz.to_int() {
        if ping[i - 1] < 0.0 && ping[i] >= 0.0 {
          rises += 1
        }
      }
      let mut bounded = true
      let mut peak_at_one_second = 0.0
      for i in 0..<length {
        let t = i.to_double() / hz
        let fade_in = (t * 2000.0).min(1.0)
        bounded = bounded &&
          ping[i].abs() <= 0.75 * fade_in * @math.exp(-4.0 * t) * (1.0 + 1.0e-6)
        if t >= 1.0 && t < 1.0 + 1.0 / 440.0 {
          peak_at_one_second = peak_at_one_second.max(ping[i].abs())
        }
      }
      ping[0] == 0.0 &&
      ping[length - 1] != 0.0 &&
      ping[length] == 0.0 &&
      rises == 439 &&
      bounded &&
      peak_at_one_second >= 0.6 * @math.exp(-4.0 * (1.0 + 1.0 / 440.0))
    },
    max_success=20,
  )
}

///|
test "prop: burst is 0.3 s of the same uniform white noise, decaying at 14 per second" {
  @qc.quick_check_fn_error(
    (raw : Int32) => {
      let hz = rate_of(raw)
      let length = (hz * 0.3).round().to_int()
      let burst = read(generated_store(hz), sample("burst"), length + 1)
      let again = read(generated_store(hz), sample("burst"), length + 1)
      let mut bounded = true
      let mut sum = 0.0
      let mut squares = 0.0
      for i in 0..<length {
        let envelope = 0.85 * @math.exp(-14.0 * i.to_double() / hz)
        bounded = bounded && burst[i].abs() <= envelope * (1.0 + 1.0e-6)
        let white = burst[i] / envelope
        sum += white
        squares += white * white
      }
      let n = length.to_double()
      burst == again &&
      burst[length - 1] != 0.0 &&
      burst[length] == 0.0 &&
      bounded &&
      (sum / n).abs() < 0.05 &&
      (squares / n - 1.0 / 3.0).abs() < 0.03
    },
    max_success=20,
  )
}

///|
test "prop: a load refuses a recording at a rate other than the store's" {
  @qc.quick_check_fn(
    (pair : (Int32, Int32)) => {
      let hz = rate_of(pair.0)
      let recorded_at = hz.to_int() + pair.1 % 3
      let refused = raised(() => {
        let recording = @sounds.Recording::from_mono(
          [0.5],
          @moondsp.SampleRate(recorded_at.to_double()),
        )
        recording.register(
          bank_store(),
          sample("piano_c4"),
          @moondsp.SampleRate(hz),
        )
      })
      match refused {
        None => recorded_at.to_double() == hz
        Some(@sounds.SampleRefused::OtherRate(r) as error) =>
          r == recorded_at.to_double() && r != hz && "\{error}".contains("\{r}")
        Some(_) => false
      }
    },
    max_success=200,
  )
}

///|
test "a load refuses a recording with a sample a float cannot hold" {
  for bad in [0.0 / 0.0, 1.0 / 0.0, 1.0e300] {
    let store = bank_store()
    let refused = raised(() => {
      let rate = @moondsp.SampleRate(48000.0)
      @sounds.Recording::from_mono([0.5, Float::from_double(bad)], rate).register(
        store,
        sample("piano_c4"),
        rate,
      )
    })
    match refused {
      Some(@sounds.SampleRefused::NotFinite(refused) as error) => {
        assert_eq(refused.name(), "piano_c4")
        assert_true("\{error}".contains("piano_c4"))
      }
      _ => fail("\{bad} was not refused")
    }
    assert_true(!store.has(id=slot_of(sample("piano_c4"))))
  }
}

///|
test "prop: a store holds the generated samples and each recording, as given" {
  @qc.quick_check_fn_error(
    (input : (Int32, Int32, Array[Int32])) => {
      let (raw, mask, values) = input
      let hz = rate_of(raw)
      let given : Array[(@sound.Sound, Array[Double])] = []
      for k, s in @sounds.recorded() {
        if ((mask >> k) & 1) == 1 {
          let waveform = values.map(v => v.to_double() / 2147483648.0)
          waveform.push((k + 1).to_double() / 64.0)
          given.push((s, waveform))
        }
      }
      let store = generated_store(hz)
      let rate = @moondsp.SampleRate(hz)
      for (s, waveform) in given {
        let pcm = FixedArray::makei(waveform.length(), i => {
          Float::from_double(waveform[i])
        })
        @sounds.Recording::from_mono(pcm, rate).register(store, s, rate)
      }
      let held = @sound.Catalog::standard()
        .samples()
        .iter()
        .all(s => {
          store.has(id=slot_of(s)) ==
          (generated().contains(s) || given.iter().any(g => g.0 == s))
        })
      let as_given = given
        .iter()
        .all(entry => {
          let (s, waveform) = entry
          let expected = waveform.map(x => Float::from_double(x).to_double())
          expected.push(0.0)
          read(store, s, expected.length()) == expected
        })
      held && as_given
    },
    max_success=50,
  )
}

///|
test "recordings snapshot mutable PCM and count frames by layout" {
  let rate = @moondsp.SampleRate(48000.0)
  let pcm : FixedArray[Float] = [0.25, -0.5]
  let mono = @sounds.Recording::from_mono(pcm, rate)
  let stereo = @sounds.Recording::from_stereo(pcm, rate).unwrap()
  pcm[0] = 1.0
  pcm[1] = 0.0
  assert_true(mono.layout() is Mono)
  assert_true(stereo.layout() is Stereo)
  assert_eq(mono.frames().0, 2)
  assert_eq(stereo.frames().0, 1)
  for recording in [mono, stereo] {
    assert_eq(recording.scalar_count().0, 2)
    assert_eq(recording.samples()[0], 0.25F)
    assert_eq(recording.samples()[1], -0.5F)
  }
  assert_true(@sounds.Recording::from_stereo([1.0], rate) is None)
}

///|
test "a load the store has no room for keeps the samples before it" {
  let store = bank_store(capacity=80000)
  assert_true(
    raised(() => @sounds.load_generated(store, @moondsp.SampleRate(48000.0)))
    is Some(@sounds.SampleRefused::Limit(s, Memory)) &&
    s == sample("burst"),
  )
  assert_true(store.has(id=slot_of(sample("ping"))))
  assert_true(!store.has(id=slot_of(sample("burst"))))
}

///|
test "the burst alone fits a store too small for the ping" {
  let store = bank_store(capacity=14400)
  let burst = sample("burst")
  @sounds.load_generated(store, @moondsp.SampleRate(48000), samples=[burst])
  assert_true(store.has(id=slot_of(burst)))
  assert_false(store.has(id=slot_of(sample("ping"))))
}

///|
test "an instrument has no waveform to load" {
  let data = FixedArray::make(8, (0.0 : Float))
  let result = Ok(
    @sounds.register_pcm(bank_store(), @sound.kick, data, layout=Mono),
  ) catch {
    error => Err(error)
  }
  guard result is Err(NotASample(sound)) else { fail("the kick is no sample") }
  assert_eq(sound, @sound.kick)
}

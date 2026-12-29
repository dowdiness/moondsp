///|
fn bank_store(capacity~ : Int32 = 400000) -> @moondsp.SampleStore {
  try! @moondsp.SampleStore(
    max_entries=@palette.Catalog::standard().samples().length(),
    max_frames=FrameCount(150000),
    capacity=ScalarCount(capacity),
  )
}

///|
fn rate_of(raw : Int32) -> Double {
  (8000 + (raw % 88001).abs()).to_double()
}

///|
fn sample(name : String) -> @palette.Sample {
  let catalog = @palette.Catalog::standard()
  catalog.sample(catalog.find(name).unwrap()).unwrap()
}

///|
fn generated() -> Array[@palette.Sample] {
  [
    for s in @palette.Catalog::standard().samples() if s.waveform
    is Generated(_) => s
  ]
}

///|
fn read(
  store : @moondsp.SampleStore,
  sample : @palette.Sample,
  count : Int32,
) -> Array[Double] {
  let reader = @moondsp.SamplePlayer(store)
  let block = @moondsp.StereoBuffer::filled(count)
  ignore(
    reader.fill(
      block,
      number=@moondsp.SampleNumber::assume_valid(sample.sound.slot.to_double()),
      pitch=sample.sound.root.midi,
      speed=1.0,
    ),
  )
  Array::makei(count, i => block.left[i].to_double())
}

///|
fn generated_store(hz : Double) -> @moondsp.SampleStore raise {
  let store = bank_store()
  @presets.load_generated(store, @moondsp.SampleRate(hz))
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
  assert_eq(generated().map(s => s.sound.name()), ["ping", "burst"])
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
        let recording = @presets.Recording::from_mono(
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
        Some(@presets.SampleRefused::OtherRate(r) as error) =>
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
      @presets.Recording::from_mono([0.5, Float::from_double(bad)], rate).register(
        store,
        sample("piano_c4"),
        rate,
      )
    })
    match refused {
      Some(@presets.SampleRefused::NotFinite(refused) as error) => {
        assert_eq(refused.sound.name(), "piano_c4")
        assert_true("\{error}".contains("piano_c4"))
      }
      _ => fail("\{bad} was not refused")
    }
    assert_true(!store.has(id=sample("piano_c4").sound.slot))
  }
}

///|
test "prop: a store holds the generated samples and each recording, as given" {
  @qc.quick_check_fn_error(
    (input : (Int32, Int32, Array[Int32])) => {
      let (raw, mask, values) = input
      let hz = rate_of(raw)
      let given : Array[(@palette.Sample, Array[Double])] = []
      for k, s in @presets.recorded() {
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
        @presets.Recording::from_mono(pcm, rate).register(store, s, rate)
      }
      let held = @palette.Catalog::standard()
        .samples()
        .iter()
        .all(s => {
          store.has(id=s.sound.slot) ==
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
  let mono = @presets.Recording::from_mono(pcm, rate)
  let stereo = @presets.Recording::from_stereo(pcm, rate).unwrap()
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
  assert_true(@presets.Recording::from_stereo([1.0], rate) is None)
}

///|
test "a load the store has no room for keeps the samples before it" {
  let store = bank_store(capacity=80000)
  assert_true(
    raised(() => @presets.load_generated(store, @moondsp.SampleRate(48000.0)))
    is Some(@presets.SampleRefused::Limit(s, Memory)) &&
    s == sample("burst"),
  )
  assert_true(store.has(id=sample("ping").sound.slot))
  assert_true(!store.has(id=sample("burst").sound.slot))
}

///|
test "the burst alone fits a store too small for the ping" {
  let store = bank_store(capacity=14400)
  let burst = sample("burst")
  @presets.load_generated(store, @moondsp.SampleRate(48000), samples=[burst])
  assert_true(store.has(id=burst.sound.slot))
  assert_false(store.has(id=sample("ping").sound.slot))
}

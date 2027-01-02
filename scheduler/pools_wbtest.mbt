///|
fn sound(
  name : String,
  hz : Double,
  voices~ : Int32 = 2,
  body? : Double,
  past? : Double,
) -> PoolSpec raise {
  let patch = @moondsp.Patch::build(patch => {
    let wave = patch.oscillator(hz, waveform=Saw)
    let wave = match past {
      Some(seconds) => wave.ago(patch.constant(seconds), longest_s=seconds)
      None => wave
    }
    wave *
    patch.adsr(
      gate=patch.gate(@control.Control::Gate),
      attack=0.0,
      decay=0.0,
      sustain=1.0,
      release=0.001,
    )
  })
  let body = body.map(hz => {
    @moondsp.Patch::build(patch => patch.input().lowpass(cutoff_hz=hz))
  })
  { name, patch, body, voices, }
}

///|
fn play_note(pool : Pool) -> @moondsp.VoiceHandle raise {
  guard pool.voices.note_on((), value=(_, _) => @control.ControlValue::absent())
    is Started(handle) else {
    fail("the note does not start")
  }
  handle
}

///|
test "a sound keeps its voices by its name, and gives them back when they are silent" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=64,
  )
  let scheduler = PatternScheduler(@port.key, tempo=@meter.Tempo(120.0), ctx~, sounds=[
    sound("a", 100.0),
    sound("b", 100.0),
  ])
  let change = sounds => scheduler.prepare_pools(sounds).commit()
  let pools = () => scheduler.compiled.pools
  let (a, b) = (pools()[0], pools()[1])
  // Moved, and one with another patch.
  change([sound("b", 200.0), sound("a", 100.0)])
  assert_true(physical_equal(pools()[0], b) && physical_equal(pools()[1], a))
  assert_true(b.voices.default_value(Gain) is Some(_))
  // Only prepared: nothing has changed.
  ignore(scheduler.prepare_pools([sound("c", 100.0)]))
  assert_eq(pools().length(), 2)
  // A sound that is gone rings out behind the others, and is taken up by its name.
  let handle = play_note(a)
  change([sound("b", 200.0), sound("c", 100.0)])
  assert_eq(pools().length(), 3)
  assert_true(physical_equal(pools()[2], a))
  change([sound("a", 300.0), sound("b", 200.0)])
  assert_eq(pools().length(), 2)
  assert_true(physical_equal(pools()[0], a))
  assert_true(a.voices.voice_state(handle) is Active)
  // Not with another number of voices, or another body.
  change([sound("a", 300.0, voices=3), sound("b", 200.0, body=900.0)])
  assert_eq(pools().length(), 3)
  assert_true(physical_equal(pools()[2], a))
  assert_false(physical_equal(pools()[1], b))
  // However many come and go, what is silent does not stay.
  ignore(a.voices.silence_voice(handle))
  let block = ctx.make_stereo_buffer()
  for i in 0..<20 {
    change([sound("x\{i}", 200.0, body=900.0)])
    // A body is over when it was quiet for a block.
    for _ in 0..<4 {
      ignore(scheduler.process(output=block.mut_view(end=64)))
    }
    assert_true(pools().length() <= 3)
  }
  change([sound("b", 200.0)])
  assert_eq(pools().length(), 1)
}

///|
/// What rings out after sounds came and went, one after the other, each with a held note.
fn left_ringing(names : Array[String], past? : Double) -> Array[String] raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=64,
  )
  let scheduler = PatternScheduler(@port.key, tempo=@meter.Tempo(120.0), ctx~, sounds=[
    sound("first", 100.0),
  ])
  for name in names {
    ignore(play_note(scheduler.compiled.pools[0]))
    scheduler.prepare_pools([sound(name, 100.0, past?)]).commit()
  }
  scheduler.compiled.pools[1:].map(pool => pool.spec.name)
}

///|
test "at most 64 sounds ring out, and those with 348 seconds of the past, the latest" {
  let names = Array::makei(100, i => "x\{i}")
  let latest = Array::makei(64, i => "x\{98 - i}")
  assert_eq(left_ringing(names), latest)
  // Each has two voices.
  assert_eq(left_ringing(names[:5].to_owned(), past=58.0), ["x3", "x2", "x1"])
  assert_eq(left_ringing(names[:5].to_owned(), past=59.0), ["x3", "x2"])
}

///|
test "a pool remembers what its sounding voices play and what the next ones will" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=64,
  )
  let pool = Pool(sound("a", 100.0, past=0.5), ctx)
  assert_eq(pool.voices.past(), 1.0)
  ignore(play_note(pool))
  pool.voices.set_patch(sound("a", 100.0, past=0.25).patch)
  assert_eq(pool.voices.past(), 1.0)
  pool.voices.silence_all()
  pool.voices.set_patch(sound("a", 100.0).patch)
  assert_eq(pool.voices.past(), 0.0)
}

///|
test "a note is over when the body that it rings in is" {
  let tail = (spec : PoolSpec) => spec.tail(_ => None).unwrap()
  let finishes = (spec : PoolSpec) => spec.finishes_after(_ => None).unwrap()
  let alone = sound("a", 100.0)
  // A lowpass at 20 Hz rings for 8.63 nepers, of 1 / (2 pi 20) s * max(2 q, 1 / q) each.
  let in_body = sound("a", 100.0, body=20.0)
  assert_true(tail(in_body) > tail(alone) + 0.06)
  assert_true(finishes(in_body) > finishes(alone) + 0.06)
}

///|
test "a row has room for the sound with the most controls" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=64,
  )
  let scheduler = PatternScheduler(@port.key, tempo=@meter.Tempo(120.0), ctx~, sounds=[
    sound("a", 100.0),
  ])
  let rows = scheduler.compiled.rows
  rows[3].serials[2] = 5L
  scheduler.compiled.set_pools(scheduler.compiled.pools)
  assert_eq(rows[3].serials.length(), controls.length())
  rows[3].fit(controls.length() + 7)
  assert_eq(rows[3].serials.length(), controls.length() + 7)
  assert_eq(rows[3].serials[2], 5L)
  assert_eq(rows[3].serials[controls.length() + 6], 0L)
}

///|
test "a sound with another patch is asked again what its notes need to know" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=64,
  )
  let plain = sound("a", 100.0)
  let quiet = {
    ..plain,
    patch: @moondsp.Patch::build(patch => {
      patch.oscillator(100.0, waveform=Saw) *
      patch.param(@control.Control::Gain, default=0.25)
    }),
  }
  let scheduler = PatternScheduler(@port.key, tempo=@meter.Tempo(120.0), ctx~, sounds=[
    plain,
  ])
  let gain = () => scheduler.compiled.pools[0].layout.defaults.gain
  scheduler.prepare_pools([quiet]).commit()
  assert_true(gain().unwrap_or(1.0) == 0.25)
  scheduler.prepare_pools([plain]).commit()
  assert_true(gain().unwrap_or(1.0) == 1.0)
}

///|
/// What is heard of a note that rings in a body, with `edit` made after its gate is closed,
/// from there on. Another note starts 16 blocks later when `again`.
fn rung(
  edit : ArrayView[PoolSpec]?,
  again~ : Bool,
  block~ : Int32,
) -> Array[Float] raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=block,
  )
  let scheduler = PatternScheduler(@port.key, tempo=@meter.Tempo(120.0), ctx~, sounds=[
    sound("plate", 100.0, body=40.0),
  ])
  let output = ctx.make_stereo_buffer()
  let heard = []
  let hear = (samples : Int32) => {
    for _ in 0..<(samples / block) {
      ignore(scheduler.process(output=output.mut_view(end=block)))
      for i in 0..<block {
        heard.push(output.left[i])
      }
    }
  }
  let handle = play_note(scheduler.compiled.pools[0])
  hear(1024)
  ignore(scheduler.compiled.pools[0].voices.note_off(handle))
  hear(128)
  heard.clear()
  if edit is Some(sounds) {
    scheduler.prepare_pools(sounds).commit()
  }
  hear(128)
  if again {
    ignore(play_note(scheduler.compiled.pools[0]))
  }
  hear(1024)
  heard
}

///|
test "an edit of a sound, its body or its name leaves what rings as it was" {
  for block in [64, 128] {
    let unchanged = rung(None, again=false, block~)
    assert_true(unchanged[:128].iter().any(x => x.abs() > 1.0e-4))
    for
      edit in [
        sound("plate", 200.0, body=40.0), // another patch
        sound("plate", 100.0, body=900.0), // another body
        sound("plate", 100.0), // no body
        sound("bell", 100.0, body=40.0), // another name
      ] {
      assert_eq(rung(Some([edit]), again=false, block~), unchanged)
    }
    // A later note sounds in the new body.
    let edited = Some([sound("plate", 100.0, body=900.0)][:])
    let later = rung(edited, again=true, block~)
    let dull = rung(None, again=true, block~)
    assert_eq(later[:128], unchanged[:128])
    assert_true(
      later[128:]
      .iter()
      .zip(dull[128:].iter())
      .any(pair => (pair.0 - pair.1).abs() > 0.1),
    )
  }
}

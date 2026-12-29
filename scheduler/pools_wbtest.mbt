///|
fn sound(
  name : String,
  hz : Double,
  voices~ : Int32 = 2,
  body? : Double,
) -> PoolSpec raise {
  let patch = @moondsp.Patch::build(patch => {
    patch.oscillator(hz, waveform=Saw) *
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
  { name, patch, body, voices, takes_shape: false, }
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
  let scheduler = PatternScheduler(
    @port.key,
    tempo=@transport.Tempo(120.0),
    ctx~,
    sounds=[sound("a", 100.0), sound("b", 100.0)],
  )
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
test "a row has room for the sound with the most controls" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(8000.0),
    block_size=64,
  )
  let scheduler = PatternScheduler(
    @port.key,
    tempo=@transport.Tempo(120.0),
    ctx~,
    sounds=[sound("a", 100.0)],
  )
  let rows = scheduler.compiled.rows
  rows[3].values[2] = @control.ControlValue(0.25)
  scheduler.compiled.set_pools(scheduler.compiled.pools)
  assert_eq(rows[3].values.length(), controls.length())
  rows[3].fit(controls.length() + 7)
  assert_eq(rows[3].values.length(), controls.length() + 7)
  assert_eq(rows[3].serials.length(), controls.length() + 7)
  assert_eq(rows[3].values[2].unwrap_or(0.0), 0.25)
  assert_true(rows[3].values[controls.length() + 6].is_absent())
}

///|
fn active_handle(
  engine : ClapSynth,
  note_id~ : Int32,
  key~ : Int32,
) -> @moondsp.VoiceHandle {
  let index = engine.active_notes
    .index_for_map_key(note_map_key(note_id, key))
    .unwrap()
  engine.active_notes.handle_at(index)
}

///|
test "a note starts from its key, velocity and each parameter bus, and reads no other control" {
  let params = FixedArray::makei(5, i => 10.0 + i.to_double())
  let note = ClapNote(params)
  note.key = 69.0
  note.velocity = 0.5
  let cases : Array[(ClapControl, Double?)] = [
    (Note, Some(69.0)),
    (Velocity, Some(0.5)),
    (Gain, Some(params[PARAM_VOICE_GAIN])),
    (Cutoff, Some(params[PARAM_CUTOFF_HZ])),
    (Resonance, Some(params[PARAM_RESONANCE])),
    (Pan, Some(params[PARAM_PAN])),
    (Gate, None),
  ]
  for pair in cases {
    let (key, expected) = pair
    let value = note.value(key)
    match expected {
      Some(read) => assert_eq(value.get(), Some(read))
      None => assert_true(value.is_absent())
    }
  }
}

///|
test "a note-on the voice pool refuses leaves the earlier note on its key sounding" {
  for note_id in [-1, 5] {
    let engine = ClapSynth(sample_rate=48000.0, max_block_size=64, max_voices=2)
    assert_true(engine.note_on(note_id~, key=60, velocity=1.0))
    let held = active_handle(engine, note_id~, key=60)
    // A cutoff outside the filter's domain, which the host setter refuses.
    engine.params[PARAM_CUTOFF_HZ] = 0.0
    assert_true(!engine.note_on(note_id~, key=60, velocity=1.0))
    engine.params[PARAM_CUTOFF_HZ] = DEFAULT_CUTOFF_HZ
    assert_true(
      engine.pool.voice_state(held) is @moondsp.VoiceState::Active,
      msg="\{note_id}",
    )
    assert_true(engine.note_off(note_id~, key=60), msg="\{note_id}")
  }
}

///|
test "retriggering a key in a full pool reuses that key's voice and cuts no other note" {
  for note_id in [-1, 5] {
    let engine = ClapSynth(sample_rate=48000.0, max_block_size=64, max_voices=2)
    // The other key's note is the oldest, the voice a full pool steals.
    assert_true(engine.note_on(note_id=-1, key=64, velocity=1.0))
    let other = active_handle(engine, note_id=-1, key=64)
    assert_true(engine.note_on(note_id~, key=60, velocity=1.0))
    let earlier = active_handle(engine, note_id~, key=60)
    assert_true(engine.note_on(note_id~, key=60, velocity=1.0))
    let later = active_handle(engine, note_id~, key=60)
    assert_eq(later.slot(), earlier.slot(), msg="\{note_id}")
    assert_true(
      engine.pool.voice_state(other) is @moondsp.VoiceState::Active,
      msg="\{note_id}",
    )
    assert_true(engine.note_off(note_id=-1, key=64), msg="\{note_id}")
  }
}

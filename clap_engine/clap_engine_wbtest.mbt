///|
test "a note starts from its key, velocity and each parameter bus, and reads no other control" {
  let params = FixedArray::makei(5, i => 10.0 + i.to_double())
  let note = ClapNote(params)
  note.key = 69.0
  note.velocity = 0.5
  let expected : Map[@moondsp.Control, Double] = Map([
    (Note, 69.0),
    (Velocity, 0.5),
    (Gain, params[CLAP_PARAM_VOICE_GAIN]),
    (Lpf, params[CLAP_PARAM_CUTOFF_HZ]),
    (LpfResonance, params[CLAP_PARAM_RESONANCE]),
    (Pan, params[CLAP_PARAM_PAN]),
  ])
  for key in @moondsp.Control::all() {
    let value = @moondsp.ControlSource::value(note, key)
    match expected.get(key) {
      Some(read) => assert_eq(value.get(), Some(read))
      None => assert_true(value.is_absent())
    }
  }
}

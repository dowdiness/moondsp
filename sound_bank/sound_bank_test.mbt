///|
test "VoicePatch::instrument wires per-voice and shared-body controls cleanly" {
  let voice = @sound_bank.VoicePatch::instrument(
    voices=2,
    voice=(patch, controls) => {
      let brightness = controls.follow(
        "brightness",
        min=0.0,
        max=1.0,
        default=0.5,
      )
      let punch = controls.onset("punch", min=0.0, max=1.0, default=0.25)
      let env = patch.adsr(
        gate=controls.gate(),
        attack=0.005,
        decay=0.1,
        sustain=0.5,
        release=0.1,
      )
      let osc = patch.oscillator(controls.pitch(), waveform=Saw) *
        punch.range(low=0.5, high=1.0)
      osc.lowpass(cutoff_hz=brightness.bind(scale=4000.0)).shaped_by(env)
    },
    body=(patch, controls) => {
      let warmth = controls.live("warmth", min=0.0, max=1.0, default=0.7)
      patch
      .stereo_input()
      .lowpass(cutoff_hz=warmth.range(low=600.0, high=8000.0))
    },
  )
  assert_eq(voice.voices(), 2)
}

///|
test "check_past accepts totals up to MAX_PAST and rejects sums above it" {
  assert_eq(
    @sound_bank.check_past(0.0, "echo", @graph.MAX_PAST),
    Ok(@graph.MAX_PAST),
  )
  match @sound_bank.check_past(@graph.MAX_PAST, "echo", 1.0) {
    Ok(_) => fail("expected check_past to reject sum exceeding MAX_PAST")
    Err(why) => {
      assert_true(why.contains("echo"))
      assert_true(why.contains("\{@graph.MAX_PAST}"))
    }
  }
}

// #649: End-to-end Player / @render.replay verification that the existing
// VoicePatch::instrument(voices~, voice~, body~) abstraction already supports
// a persistent shared resonator after the voice sum with live pickup control
// and voice-steal immunity, without introducing another public instrument type.

///|
fn shared_delay_plate(
  voices~ : Int32 = 1,
) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(
    voices~,
    voice=(b, inst) => {
      let hardness = inst.onset("hardness", default=0.5)
      let freq = b.param(Note, default=220.0, unit=MidiToHz)
      let env = b.adsr(
        gate=b.gate(Gate),
        attack=0.001,
        decay=0.015,
        sustain=0.0,
        release=0.005,
      )
      b.sine(freq).shaped_by(env, level=1.0) *
      hardness.range(low=0.05, high=1.0)
    },
    body=(b, body) => {
      let pickup = body.live("pickup", default=0.5)
      b
      .stereo_input()
      .delay(max_delay_s=0.05, delay_s=0.004, feedback=0.88)
      .shaped_by(pickup.range(low=0.25, high=1.0), level=1.0)
    },
  )
}

///|
fn window_peak(audio : @render.Audio, start : Int32, end : Int32) -> Double {
  let samples = audio.samples
  let mut peak = 0.0
  for i in start..<end {
    let l = samples[i * 2].to_double().abs()
    let r = samples[i * 2 + 1].to_double().abs()
    peak = peak.max(l).max(r)
  }
  peak
}

///|
test "#649 e2e: VoicePatch::instrument body~ preserves tail across 1-voice steal and responds to live pickup" {
  let sounds = @presets.standard().add_instrument(
    "shared_plate",
    shared_delay_plate(voices=1),
  )
  let catalog = sounds.catalog()
  let score = "bpm(120);note(\"C4 ~ ~ ~\").s(\"shared_plate\").param(\"hardness\", 1.0)"

  // Take 1: baseline pickup stays at default (0.5 -> gain 0.625).
  let p_base = @render.player(sounds~)
  p_base.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()
  let base = @render.capture(p_base, Frames(24000))

  // Take 2: raise pickup to 1.0 at frame 4800 (100 ms, while voice is already
  // finished and only the shared delay body is ringing).
  let p_move = @render.player(sounds~)
  p_move.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()
  let pickup = p_move.control(instrument="shared_plate", name="pickup")
  let moved = @render.replay(p_move, Frames(24000), events=[
    { frame: 4800, handle: pickup, value: 1.0, },
  ])

  // Before frame 4800 both takes are identical.
  let pre_base = window_peak(base, 0, 4800)
  let pre_move = window_peak(moved, 0, 4800)
  assert_true((pre_base - pre_move).abs() < 1.0e-7)

  // After frame 4800 the ringing shared tail scales up immediately (~1.6x).
  let post_base = window_peak(base, 5000, 9600)
  let post_move = window_peak(moved, 5000, 9600)
  assert_true(post_base > 0.01)
  assert_true(post_move > post_base * 1.45)
}

///|
/// A resonator still loud half a second after its exciter stops.
fn long_plate() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(
    voices=1,
    voice=(b, _) => {
      let env = b.adsr(
        gate=b.gate(Gate),
        attack=0.001,
        decay=0.015,
        sustain=0.0,
        release=0.005,
      )
      b
      .sine(b.param(Note, default=220.0, unit=MidiToHz))
      .shaped_by(env, level=1.0)
    },
    body=(b, _) => {
      b.stereo_input().delay(max_delay_s=0.1, delay_s=0.05, feedback=0.95)
    },
  )
}

///|
test "a shared body rings through a player after its last voice stops" {
  let sounds = @presets.standard().add_instrument("long_plate", long_plate())
  let player = @render.player(sounds~)
  // The note's gate closes after 25 ms, so its voice is idle long before the
  // window. A gate still open there would leave the voice sounding.
  player
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4 ~ ~ ~\").s(\"long_plate\").gate(0.05)",
      catalog=sounds.catalog(),
    ).to_song(),
  )
  .start()
  let audio = @render.capture(player, Frames(24000))
  assert_true(window_peak(audio, 12000, 24000) > 0.05)
}

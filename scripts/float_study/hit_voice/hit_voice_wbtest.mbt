// A strike while ringing starts each envelope from the level it is at, with
// the new attack, as STRIKE's does: neither a new decay of no samples nor an
// earlier strike's instant attack may move the level before the attack.

///|
fn wb_rate() -> @dsp.SampleRate {
  @dsp.SampleRate::SampleRate(48000.0) catch {
    _ => abort("48 kHz is a sample rate")
  }
}

///|
fn wb_tuning(
  decay_s : Double,
  drop_ratio : Double,
  drop_decay_s : Double,
) -> HitTuning raise {
  HitTuning(
    step_turns=110.0 / 48000.0,
    ratio=1.5,
    peak_turns=0.25,
    decay_s~,
    depth_decay_share=0.5,
    pitch_drop_ratio=drop_ratio,
    pitch_drop_decay_s=drop_decay_s,
    drive=1.0,
    sample_rate=wb_rate(),
  )
}

///|
test "struck while ringing, amplitude and depth start their attack from where they are, whatever the new decay" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32)) => {
    let attack_s = (1 + (input.0 % 240).reinterpret_as_int()).to_double() /
      48000.0
    // A hit that rings for 0.2 s after its attack, struck again partway
    // through its decay by one whose decays take 0 to 4 samples.
    let first = wb_tuning(0.2, 1.0, 0.0)
    let second_decay = (input.1 % 5).reinterpret_as_int()
    let second = wb_tuning(second_decay.to_double() / 48000.0, 1.0, 0.0)
    let voice = HitVoice(attack_s~, sample_rate=wb_rate(), tuning=first)
    voice.strike(first)
    // Past the peak (an attack of at most 241 samples), then up to 0.1 s
    // further into the decay.
    for _ in 0..<300 {
      if voice.amplitude.level() < 1.0 && voice.amplitude.stage() is Decay {
        break
      }
      ignore(voice.tick())
    }
    for _ in 0..<(input.2 % 4800).reinterpret_as_int() {
      ignore(voice.tick())
    }
    let amplitude = voice.amplitude.level()
    let depth = voice.depth.level()
    voice.strike(second)
    (voice.amplitude.level() == amplitude &&
    voice.depth.level() == depth &&
    voice.amplitude.stage() is Attack &&
    voice.depth.stage() is Attack)
    |> @qc.classify(second_decay == 0, "a decay of no samples")
  })
}

///|
test "struck while ringing after a drop struck from silence, the drop rises from where it is over the attack" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32)) => {
    let attack_s = (1 + (input.0 % 240).reinterpret_as_int()).to_double() /
      48000.0
    let dropping = wb_tuning(0.5, 2.0, 0.05)
    let voice = HitVoice(attack_s~, sample_rate=wb_rate(), tuning=dropping)
    // From silence the drop starts at its peak, with no attack.
    voice.strike(dropping)
    let at_peak = voice.pitch_drop.level() == 1.0 &&
      voice.pitch_drop.stage() is Decay
    for _ in 0..<(1 + (input.1 % 2000).reinterpret_as_int()) {
      ignore(voice.tick())
    }
    let drop = voice.pitch_drop.level()
    voice.strike(dropping)
    // The ticks end before the drop's 2,400-sample decay, below its peak.
    at_peak &&
    voice.pitch_drop.level() == drop &&
    voice.pitch_drop.stage() is Attack
  })
}

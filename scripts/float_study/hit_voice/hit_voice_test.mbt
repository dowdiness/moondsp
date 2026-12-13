// The measured voice must play what a voice should for its figures to mean
// anything: the same samples in blocks as ticked, each finite and within ±1,
// and a second strike before a tick sounding as that strike alone.

///|
const RATE : Double = 48000.0

///|
fn rate() -> @dsp.SampleRate {
  @dsp.SampleRate::SampleRate(RATE) catch {
    _ => abort("48 kHz is a sample rate")
  }
}

///|
/// `seed` and `salt` mixed into well-spread bits (a 32-bit finalizer).
fn mix(seed : UInt32, salt : UInt32) -> UInt32 {
  let mut x = seed ^ (salt * 0x9E3779B9)
  x = (x ^ (x >> 16)) * 0x85EBCA6B
  x = (x ^ (x >> 13)) * 0xC2B2AE35
  x ^ (x >> 16)
}

///|
/// `bits` as a fraction from 0 to 1 in 1000 steps.
fn fraction(bits : UInt32) -> Double {
  (bits % 1001).reinterpret_as_int().to_double() / 1000.0
}

///|
/// A hit drawn from `seed`: any pitch, ratio, depth, drive and pitch drop,
/// with decays often of no samples or of one.
fn random_tuning(seed : UInt32) -> @hit_voice.HitTuning raise {
  let bits = (salt : UInt32) => mix(seed, salt)
  let decay_s = match bits(4) % 4 {
    0 => 0.0
    1 => 0.5 / RATE
    _ => 0.001 + 0.499 * fraction(bits(5))
  }
  @hit_voice.HitTuning(
    step_turns=(20.0 + 1980.0 * fraction(bits(1))) / RATE,
    ratio=0.5 + 3.5 * fraction(bits(2)),
    peak_turns=fraction(bits(3)),
    decay_s~,
    depth_decay_share=match bits(6) % 4 {
      0 => 0.0
      1 => 1.0e-5
      2 => 1.0
      _ => fraction(bits(7))
    },
    pitch_drop_ratio=if bits(8) % 2 == 0 {
      1.0
    } else {
      1.0 + 3.0 * fraction(bits(9))
    },
    pitch_drop_decay_s=0.05 * fraction(bits(12)),
    drive=if bits(11) % 4 == 0 { 1.0 } else { 1.0 + 7.0 * fraction(bits(10)) },
    sample_rate=rate(),
  )
}

///|
/// An attack drawn from `seed`: none, one sample, or up to 10 ms.
fn random_attack(seed : UInt32) -> Double {
  match mix(seed, 1) % 3 {
    0 => 0.0
    1 => 1.0 / RATE
    _ => 480.0 * fraction(mix(seed, 2)) / RATE + 1.0 / RATE
  }
}

///|
/// Strike times and tunings (0 or 1) drawn from `events`: at most 20
/// strikes, two at once an eighth of the time, sometimes after the voice has
/// rung out.
fn schedule(events : Array[UInt32]) -> Array[(Int32, Int32)] {
  let strikes = []
  let mut time = 0
  for e in events[:events.length().min(20)] {
    time += match e % 8 {
      0 => 0
      1 => (e / 8 % 30000).reinterpret_as_int()
      _ => (e / 8 % 600).reinterpret_as_int()
    }
    strikes.push((time, (e >> 31).reinterpret_as_int()))
  }
  strikes
}

///|
/// The samples a voice resting on `tunings[0]` plays over `count` ticks,
/// struck at each time in `strikes` with its tuning and rendered in blocks
/// of `sizes` (cycled), cut at each strike; with no sizes, ticked one by one.
fn played(
  attack_s : Double,
  tunings : Array[@hit_voice.HitTuning],
  strikes : Array[(Int32, Int32)],
  count : Int32,
  sizes~ : Array[UInt32] = [],
) -> Array[Float] raise {
  let voice = @hit_voice.HitVoice(
    attack_s~,
    sample_rate=rate(),
    tuning=tunings[0],
  )
  let out = []
  let mut next = 0
  let mut block = 0
  while out.length() < count {
    let now = out.length()
    while next < strikes.length() && strikes[next].0 == now {
      voice.strike(tunings[strikes[next].1])
      next += 1
    }
    let until = if next < strikes.length() { strikes[next].0 } else { count }
    if sizes.is_empty() {
      out.push(voice.tick())
    } else {
      let size = (sizes[block % sizes.length()] % 300 + 1).reinterpret_as_int()
      block += 1
      let samples = FixedArray::make(size.min(until - now), (0.0 : Float))
      voice.render(samples)
      for sample in samples {
        out.push(sample)
      }
    }
  }
  out
}

///|
test "struck at any times with any tunings and rendered in blocks of any sizes, a voice plays the samples it plays ticked one by one, each finite and within ±1" {
  @qc.quick_check_fn_error(
    (input : (UInt32, UInt32, UInt32, Array[UInt32], Array[UInt32])) => {
      let attack_s = random_attack(input.2)
      let tunings = [random_tuning(input.0), random_tuning(input.1)]
      let strikes = schedule(input.3)
      let count = strikes.last().map(strike => strike.0).unwrap_or(0) + 600
      let ticked = played(attack_s, tunings, strikes, count)
      let ringing = strikes
        .windows(2)
        .iter()
        .any(pair => {
          let gap = pair[1].0 - pair[0].0
          gap > 0 && gap < 600
        })
      (ticked == played(attack_s, tunings, strikes, count, sizes=input.4) &&
      ticked.all(sample => sample.is_finite() && sample.abs() <= 1.000001))
      |> @qc.classify(ringing, "struck while ringing")
      |> @qc.classify(input.4.length() > 1, "blocks of several sizes")
    },
    max_success=60,
  )
}

///|
test "from silence, a voice with an attack struck twice before it plays sounds as the second strike alone, whatever it was built with or played before" {
  @qc.quick_check_fn_error((input : (UInt32, UInt32, UInt32, UInt32)) => {
    let attack_s = 480.0 * fraction(mix(input.3, 2)) / RATE + 1.0 / RATE
    let first = random_tuning(input.0)
    let second = random_tuning(input.1)
    // Built on different tunings: a strike from silence moves pitch and
    // drive at once, so neither the build nor the first strike is heard.
    let voices = [first, second].map(tuning => {
      @hit_voice.HitVoice(attack_s~, sample_rate=rate(), tuning~)
    })
    if input.2 % 2 == 0 {
      // Ring a hit out: past its attack and its amplitude decay, at most
      // 0.5 s and a 0.05 s drop.
      let hit = random_tuning(input.2)
      let ticks = (attack_s * RATE).to_int() + 24004
      for voice in voices {
        voice.strike(hit)
        for _ in 0..<ticks {
          ignore(voice.tick())
        }
      }
    }
    voices[0].strike(first)
    voices[0].strike(second)
    voices[1].strike(second)
    (Array::makei(600, _ => voices[0].tick()) ==
    Array::makei(600, _ => voices[1].tick()))
    |> @qc.classify(input.2 % 2 == 0, "after ringing out")
  })
}

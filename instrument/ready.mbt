///|
/// A part that every sound can use.
priv struct Ready {
  inputs : Array[Input]
  /// Given a value for each input.
  part : (Builder, Array[Located]) -> Value raise Mistake
}

///|
/// The ready part `name`. A sound of the same name takes its place, so a new
/// part here never breaks a text written before it.
fn ready(name : String) -> Ready? {
  match name {
    "sine" => Some(oscillator(Sine))
    "fb_sine" => Some(feedback_oscillator(Sine))
    "saw" | "sawtooth" => Some(oscillator(Saw))
    "square" => Some(oscillator(Square))
    "tri" | "triangle" => Some(oscillator(Triangle))
    "noise" =>
      Some({
        inputs: [],
        part: (builder, _) => {
          // Two noises of one sound differ.
          builder.noises += 1
          let seed = builder.noises
          builder.push([], range=@dsp.Range::of_wave(), (wires, _) => {
            wires.patch.noise(seed~)
          })
        },
      })
    "gain" =>
      Some({
        inputs: [need(SIGNAL), need("amount")],
        part: (builder, args) => builder.apply(Multiply, args[0].value, args[1]),
      })
    "max" => Some(larger_or_smaller(Max, (x, y) => x.max(y)))
    "min" => Some(larger_or_smaller(Min, (x, y) => x.min(y)))
    "ago" =>
      Some({
        inputs: [need(SIGNAL), need("time")],
        part: (builder, args) => builder.ago(args[0].value, args[1]),
      })
    "comb" => Some(comb_resonator())
    "lpf" => Some(filter(LowPass))
    "hpf" => Some(filter(HighPass))
    "bpf" => Some(filter(BandPass))
    "warm" => Some(waveshaper(Warm, "amount"))
    "fold" => Some(waveshaper(Fold, "amount"))
    "crush" => Some(waveshaper(Crush, "bits"))
    "rate" => Some(sample_hold())
    _ => None
  }
}

///|
fn need(name : String) -> Input {
  { name, usual: None, }
}

///|
fn usual(name : String, number : Double) -> Input {
  { name, usual: Some({ kind: Number(number), at: 0, }), }
}

///|
fn oscillator(waveform : @moondsp.Waveform) -> Ready {
  {
    inputs: [need("pitch"), usual("bend", 0.0)],
    part: (builder, args) => {
      let pitched = builder.has_pitch(args[0].value)
      builder.push(
        [args[0].value, args[1].value],
        range=@dsp.Range::of_wave(),
        (wires, inputs) => {
          let pitch_mod = if pitched { Some(wires.vibrato()) } else { None }
          wires.patch.oscillator(
            inputs[0],
            waveform~,
            phase=inputs[1],
            pitch_mod?,
          )
        },
      )
    },
  }
}

///|
fn feedback_oscillator(waveform : @moondsp.Waveform) -> Ready {
  {
    inputs: [need("pitch"), need("feedback"), usual("bend", 0.0)],
    part: (builder, args) => {
      builder.limit(
        args[1],
        "feedback",
        0.0,
        @dsp.MAX_OSC_FEEDBACK,
        "from 0 to \{@dsp.MAX_OSC_FEEDBACK}",
      )
      let pitched = builder.has_pitch(args[0].value)
      let has_fb = !(args[1].value is Fixed(0.0))
      let has_bend = !(args[2].value is Fixed(0.0))
      builder.push(
        [args[0].value, args[1].value, args[2].value],
        range=@dsp.Range::of_wave(),
        (wires, inputs) => {
          let pitch_mod = if pitched { Some(wires.vibrato()) } else { None }
          match (has_bend, has_fb) {
            (true, true) =>
              wires.patch.oscillator(
                inputs[0],
                waveform~,
                phase=inputs[2],
                feedback=inputs[1],
                pitch_mod?,
              )
            (false, true) =>
              wires.patch.oscillator(
                inputs[0],
                waveform~,
                feedback=inputs[1],
                pitch_mod?,
              )
            (true, false) =>
              wires.patch.oscillator(
                inputs[0],
                waveform~,
                phase=inputs[2],
                pitch_mod?,
              )
            (false, false) =>
              wires.patch.oscillator(inputs[0], waveform~, pitch_mod?)
          }
        },
      )
    },
  }
}

///|
fn comb_resonator() -> Ready {
  {
    inputs: [
      need(SIGNAL),
      need("pitch"),
      usual("decay", 1.0),
      usual("damp", 0.5),
    ],
    part: (builder, args) => {
      let signal = args[0].value
      builder.at_least(args[1], "pitch", @dsp.COMB_MIN_PITCH_HZ)
      builder.limit(
        args[2],
        "decay",
        0.0,
        @dsp.COMB_MAX_DECAY_S,
        "from 0 to \{@dsp.COMB_MAX_DECAY_S} seconds",
      )
      builder.limit(args[3], "damp", 0.0, 1.0, "from 0 to 1")
      guard !(signal is Unknown) else { return Unknown }
      builder.push(
        [signal, args[1].value, args[2].value, args[3].value],
        left=builder.left_at_0(signal),
        (_, inputs) => {
          inputs[0].comb(inputs[1], decay=inputs[2], damp=inputs[3])
        },
      )
    },
  }
}

///|
/// `of_numbers` is the same calculation of two numbers that are known before playing.
fn larger_or_smaller(
  calculation : @dsp.Calculation,
  of_numbers : (Double, Double) -> Double,
) -> Ready {
  {
    inputs: [need("a"), need("b")],
    part: (builder, args) => {
      match (args[0].value, args[1].value) {
        (Fixed(x), Fixed(y)) => Fixed(of_numbers(x, y))
        (Unknown, _) | (_, Unknown) => Unknown
        (a, b) => builder.calculate(calculation, a, b)
      }
    },
  }
}

///|
fn filter(mode : @moondsp.FilterMode) -> Ready {
  {
    inputs: [need(SIGNAL), need("cutoff"), usual("q", 0.707)],
    part: (builder, args) => {
      let signal = args[0].value
      builder.at_least(args[1], "cutoff", @dsp.MIN_SIGNAL_CUTOFF_HZ.to_double())
      let q = builder.setting(
        args[2],
        "q",
        @control.MIN_RESONANCE,
        @control.MAX_RESONANCE,
        "from \{@control.MIN_RESONANCE} to \{@control.MAX_RESONANCE}",
      )
      let left = builder.left_at_0(signal)
      builder.push([signal, args[1].value], left~, settings=[q], (wires, inputs) => {
        inputs[0].filter(mode~, cutoff_hz=inputs[1], q=wires.set(q))
      })
    },
  }
}

///|
/// With a written amount that bends nothing there is no part at all: the sound stays what it
/// was, to the last bit.
fn waveshaper(curve : @dsp.Curve, name : String) -> Ready {
  {
    inputs: [need(SIGNAL), need(name)],
    part: (builder, args) => {
      let { least, most, } = curve.amounts()
      builder.limit(args[1], name, least, most, "from \{least} to \{most}")
      let signal = args[0].value
      let amount = args[1].value
      guard !(signal is Unknown || amount is Unknown) else { return Unknown }
      if amount is Fixed(number) && curve.bends_nothing(number) {
        return signal
      }
      let left = builder.left_at_0(signal)
      let range = curve.range(
        builder.range(signal),
        amount=builder.range(amount),
      )
      builder.push([signal, amount], left~, range~, (_, inputs) => {
        match curve {
          Warm => inputs[0].warm(inputs[1])
          Fold => inputs[0].fold(inputs[1])
          Crush => inputs[0].crush(inputs[1])
        }
      })
    },
  }
}

///|
fn sample_hold() -> Ready {
  {
    inputs: [need(SIGNAL), need("hertz")],
    part: (builder, args) => {
      let signal = args[0].value
      builder.at_least(args[1], "hertz", @dsp.MIN_HOLD_RATE_HZ)
      guard !(signal is Unknown) else { return Unknown }
      builder.push(
        [signal, args[1].value],
        left=builder.left_at_0(signal),
        range=builder.range(signal),
        (_, inputs) => inputs[0].rate(inputs[1]),
      )
    },
  }
}

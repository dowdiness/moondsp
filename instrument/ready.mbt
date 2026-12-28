///|
/// A part that every sound can use.
priv struct Ready {
  inputs : Array[Input]
  /// Given a value for each input.
  part : (Builder, Array[Placed]) -> Value raise Mistake
}

///|
/// The ready part `name`. A sound of the same name takes its place, so a new
/// part here never breaks a text written before it.
fn ready(name : String) -> Ready? {
  match name {
    "sine" => Some(oscillator(Sine))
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
          builder.push([], range=(-1.0, 1.0), (wires, _) => {
            wires.patch.noise(seed~)
          })
        },
      })
    "gain" =>
      Some({
        inputs: [need(SIGNAL), need("amount")],
        part: (builder, args) => builder.apply(Multiply, args[0].value, args[1]),
      })
    "ago" =>
      Some({
        inputs: [need(SIGNAL), need("time")],
        part: (builder, args) => builder.ago(args[0].value, args[1]),
      })
    "lpf" => Some(filter(LowPass))
    "hpf" => Some(filter(HighPass))
    "bpf" => Some(filter(BandPass))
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
      builder.push([args[0].value, args[1].value], range=(-1.0, 1.0), (
        wires,
        inputs,
      ) => wires.patch.oscillator(inputs[0], waveform~, phase=inputs[1]))
    },
  }
}

///|
/// How much louder a filter makes the pitch that it makes loudest, at least 1.
fn resonance_peak(q : Double) -> Double {
  // Up to here nothing is louder than what goes in.
  if q * q <= 0.5 {
    1.0
  } else {
    q / (1.0 - 1.0 / (4.0 * q * q)).sqrt()
  }
}

///|
fn filter(mode : @moondsp.FilterMode) -> Ready {
  {
    inputs: [need(SIGNAL), need("cutoff"), usual("q", 0.707)],
    part: (builder, args) => {
      let signal = args[0].value
      let q = builder.setting(
        args[2],
        "q",
        @control.MIN_RESONANCE,
        @control.MAX_RESONANCE,
        "from \{@control.MIN_RESONANCE} to \{@control.MAX_RESONANCE}",
      )
      let left : Float? = if builder.left(signal) is Some(0.0) {
        Some(0.0)
      } else {
        None
      }
      let loudest = match q {
        Number(q) => resonance_peak(q)
        Input(_) => @double.infinity
      }
      builder.push(
        [signal, args[1].value],
        left~,
        reaches=levels => {
          if levels[1] == 0.0 {
            levels[0] * loudest
          } else {
            @double.infinity
          }
        },
        settings=[q],
        (wires, inputs) => {
          inputs[0].filter(mode~, cutoff_hz=inputs[1], q=wires.set(q))
        },
      )
    },
  }
}

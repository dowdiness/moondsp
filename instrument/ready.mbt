///|
/// A part that every instrument can use.
priv struct Ready {
  params : Array[Param]
  part : (Builder, Args) -> Value raise @mini.SourceProblem
}

///|
/// The ready part `name`. A process of the same name takes its place, so a new
/// part here never breaks an instrument written before it.
fn ready(name : String) -> Ready? {
  match name {
    "sine" => Some(oscillator(Sine))
    "saw" => Some(oscillator(Saw))
    "square" => Some(oscillator(Square))
    "triangle" => Some(oscillator(Triangle))
    "noise" =>
      Some({
        params: [],
        part: (builder, _) => {
          // Two noises of one sound differ.
          builder.noises += 1
          let seed = builder.noises
          builder.push([], ends=false, (patch, _) => patch.noise(seed~))
        },
      })
    "decay" =>
      Some({
        params: [need("time")],
        part: (builder, args) => {
          let time = args.time(0)
          builder.push([], ends=true, (patch, _) => {
            patch.decay(gate=patch.gate(Gate), time~)
          })
        },
      })
    "adsr" =>
      Some({
        params: [
          need("attack"),
          need("decay"),
          need("sustain"),
          need("release"),
        ],
        part: (builder, args) => {
          let attack = args.time(0)
          let decay = args.time(1)
          let sustain = args.level(2)
          let release = args.time(3)
          builder.push([], ends=true, (patch, _) => {
            patch.adsr(
              gate=patch.gate(Gate),
              attack~,
              decay~,
              sustain~,
              release~,
            )
          })
        },
      })
    "lowpass" => Some(filter(LowPass))
    "highpass" => Some(filter(HighPass))
    "bandpass" => Some(filter(BandPass))
    _ => None
  }
}

///|
fn need(name : String) -> Param {
  { name, usual: None, }
}

///|
fn oscillator(waveform : @moondsp.Waveform) -> Ready {
  {
    params: [need("pitch"), { name: "bend", usual: Some(0.0), }],
    part: (builder, args) => {
      builder.push([args.signal(0), args.signal(1)], ends=false, (patch, inputs) => {
        patch.oscillator(inputs[0], waveform~, phase=inputs[1])
      })
    },
  }
}

///|
fn filter(mode : @moondsp.FilterMode) -> Ready {
  {
    params: [need("signal"), need("cutoff"), { name: "q", usual: Some(0.707), }],
    part: (builder, args) => {
      let signal = args.signal(0)
      let q = args.resonance(2)
      builder.push([signal, args.signal(1)], ends=builder.ends(signal), (
        _,
        inputs,
      ) => inputs[0].filter(mode~, cutoff_hz=inputs[1], q~))
    },
  }
}

///|
/// A value for each of `params`.
priv struct Args {
  params : Array[Param]
  values : Array[Placed]
}

///|
/// A value that can move.
fn Args::signal(self : Args, index : Int32) -> Value {
  self.values[index].value
}

///|
/// The longest time, in seconds. An envelope counts its samples, and an hour of
/// them can be counted at any rate a player has.
const MAX_TIME : Double = 3600.0

///|
fn Args::time(self : Args, index : Int32) -> Double raise @mini.SourceProblem {
  self.number(
    index,
    time => time >= 0.0 && time <= MAX_TIME,
    "from 0 to \{MAX_TIME} seconds",
  )
}

///|
fn Args::level(self : Args, index : Int32) -> Double raise @mini.SourceProblem {
  self.number(index, level => level >= 0.0 && level <= 1.0, "from 0 to 1")
}

///|
fn Args::resonance(
  self : Args,
  index : Int32,
) -> Double raise @mini.SourceProblem {
  self.number(
    index,
    q => q >= @control.MIN_RESONANCE && q <= @control.MAX_RESONANCE,
    "from \{@control.MIN_RESONANCE} to \{@control.MAX_RESONANCE}",
  )
}

///|
/// A number that stays the same, in `range`.
fn Args::number(
  self : Args,
  index : Int32,
  is_in_range : (Double) -> Bool,
  range : String,
) -> Double raise @mini.SourceProblem {
  let { value, at, } = self.values[index]
  let { name, .. } = self.params[index]
  guard value is Fixed(number) else {
    raise Mistake(at, "'\{name}' has to be a number that stays the same")
  }
  guard is_in_range(number) else {
    raise Mistake(at, "'\{name}' has to be \{range}, not \{number}")
  }
  number
}

///|
/// The params of a ready part. A process of the same name takes its place, so
/// a new part here never breaks an instrument written before it.
fn ready_params(name : String) -> Array[Param]? {
  let need = name => Param::{ name, usual: None, }
  match name {
    "sine" | "saw" | "square" | "triangle" =>
      Some([need("pitch"), { name: "bend", usual: Some(0.0), }])
    "noise" => Some([])
    "decay" => Some([need("time")])
    "adsr" => Some(["attack", "decay", "sustain", "release"].map(need))
    "lowpass" | "highpass" | "bandpass" =>
      Some([need("signal"), need("cutoff"), { name: "q", usual: Some(0.707), }])
    _ => None
  }
}

///|
/// The ready part `name` with one value for each of its `ready_params`.
fn Builder::ready(
  self : Builder,
  name : String,
  args : Array[Placed],
) -> Value raise @mini.SourceProblem {
  match (name, args) {
    ("noise", _) => {
      // Two noises of one sound differ.
      self.noises += 1
      self.push(Noise(self.noises), ends=false)
    }
    ("decay", [time]) =>
      self.push(Decay(time.setting("time", Decay)), ends=true)
    ("adsr", [attack, decay, sustain, release]) =>
      self.push(
        Adsr(
          attack=attack.setting("attack", Attack),
          decay=decay.setting("decay", Decay),
          sustain=sustain.setting("sustain", Sustain),
          release=release.setting("release", Release),
        ),
        ends=true,
      )
    (_, [pitch, bend]) => {
      let waveform : @moondsp.Waveform = match name {
        "sine" => Sine
        "saw" => Saw
        "square" => Square
        _ => Triangle
      }
      self.push(
        Oscillator(waveform, pitch=pitch.value, bend=bend.value),
        ends=false,
      )
    }
    (_, [signal, cutoff, q]) => {
      let mode : @moondsp.FilterMode = match name {
        "lowpass" => LowPass
        "highpass" => HighPass
        _ => BandPass
      }
      self.push(
        Filter(
          mode,
          signal.value,
          cutoff=cutoff.value,
          q=q.setting("q", LowpassResonance),
        ),
        ends=self.ends(signal.value),
      )
    }
    _ => abort("'\{name}' has other params than \{args.length()}")
  }
}

///|
/// The longest time, in seconds. The player refuses one note that is too long to
/// count in samples at its rate, but not a whole instrument.
const MAX_TIME : Double = 3600.0

///|
/// A number that `control` admits.
fn Placed::setting(
  self : Placed,
  param : String,
  control : @moondsp.Control,
) -> Double raise @mini.SourceProblem {
  let { value, at, } = self
  guard value is Fixed(number) else {
    raise Mistake(at, "'\{param}' has to be a number that stays the same")
  }
  let is_time = control is (Attack | Decay | Release)
  guard control.admits(number) && !(is_time && number > MAX_TIME) else {
    raise Mistake(
      at,
      match control {
        Sustain => "'\{param}' has to be from 0 to 1, not \{number}"
        LowpassResonance =>
          "'\{param}' has to be at least 0.0001, not \{number}"
        _ => "'\{param}' has to be from 0 to \{MAX_TIME} seconds, not \{number}"
      },
    )
  }
  number
}

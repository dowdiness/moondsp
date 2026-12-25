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
  values : Array[(Value, Int32)],
) -> Value raise @mini.SourceProblem {
  match (name, values) {
    ("noise", _) => {
      // Two noises of one sound differ.
      self.noises += 1
      self.push(Noise(self.noises), ends=false)
    }
    ("decay", [time]) => self.push(Decay(setting(time, Decay)), ends=true)
    ("adsr", [attack, decay, sustain, release]) =>
      self.push(
        Adsr(
          attack=setting(attack, Attack),
          decay=setting(decay, Decay),
          sustain=setting(sustain, Sustain),
          release=setting(release, Release),
        ),
        ends=true,
      )
    (_, [(pitch, _), (bend, _)]) => {
      let waveform : @moondsp.Waveform = match name {
        "sine" => Sine
        "saw" => Saw
        "square" => Square
        _ => Triangle
      }
      self.push(Oscillator(waveform, pitch~, bend~), ends=false)
    }
    (_, [(signal, _), (cutoff, _), q]) => {
      let mode : @moondsp.FilterMode = match name {
        "lowpass" => LowPass
        "highpass" => HighPass
        _ => BandPass
      }
      self.push(
        Filter(mode, signal, cutoff~, q=setting(q, LowpassResonance)),
        ends=self.ends(signal),
      )
    }
    _ => abort("'\{name}' has other params than \{values.length()}")
  }
}

///|
/// A number that Mini would take for `control` too.
fn setting(
  value : (Value, Int32),
  control : @moondsp.Control,
) -> Double raise @mini.SourceProblem {
  let (value, at) = value
  guard value is Fixed(number) else {
    raise Mistake(at, "this has to be a number that stays the same")
  }
  guard control.admits(number) else {
    raise Mistake(
      at,
      match control {
        Sustain => "expected a level from 0 to 1, got \{number}"
        LowpassResonance => "expected a q of at least 0.0001, got \{number}"
        _ => "expected a time from 0 to 86400 seconds, got \{number}"
      },
    )
  }
  number
}

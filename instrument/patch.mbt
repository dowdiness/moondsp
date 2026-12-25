///|
/// Enough for a five-note chord in both ears, as the built-in sounds have.
const VOICES : Int32 = 12

///|
/// The patch a player performs. Mini's gain and pan are applied to its voices
/// by the player, and its filters come last here, open until a score sets them.
fn Sound::to_patch(
  self : Sound,
) -> @player.VoicePatch raise @player.VoicePatchError {
  @player.VoicePatch::build(voices=VOICES, patch => {
    @player.score_filters(patch, self.wire(patch))
  })
}

///|
fn Sound::wire(
  self : Sound,
  patch : @moondsp.PatchBuilder[@moondsp.Control],
) -> @moondsp.Signal[@moondsp.Control] {
  let heard = self.heard()
  let signals : Array[@moondsp.Signal[@moondsp.Control]] = []
  let signal = value => {
    match value {
      Fixed(number) => patch.constant(number)
      Moving(part) => signals[part]
    }
  }
  for i, part in self.parts {
    signals.push(
      match part {
        // A patch takes no control that reaches no output.
        _ if !heard[i] => patch.constant(0.0)
        Pitch => patch.param(Note, default=440.0, unit=MidiToHz)
        Held => patch.adsr(gate=patch.gate(Gate))
        Oscillator(waveform, pitch~, bend=Fixed(0.0)) =>
          patch.oscillator(signal(pitch), waveform~)
        Oscillator(waveform, pitch~, bend~) =>
          patch.oscillator(signal(pitch), waveform~, phase=signal(bend))
        Noise(seed) => patch.noise(seed~)
        Decay(time) => patch.decay(gate=patch.gate(Gate), time~)
        Adsr(attack~, decay~, sustain~, release~) =>
          patch.adsr(gate=patch.gate(Gate), attack~, decay~, sustain~, release~)
        Filter(mode, input, cutoff~, q~) =>
          signal(input).filter(mode~, cutoff_hz=signal(cutoff), q~)
        Sum(a, b) => signal(a) + signal(b)
        Product(a, Fixed(level)) | Product(Fixed(level), a) =>
          signal(a).gain(level)
        Product(a, b) => signal(a) * signal(b)
      },
    )
  }
  signal(self.output)
}

///|
/// Which parts reach the output.
fn Sound::heard(self : Sound) -> Array[Bool] {
  let heard = Array::make(self.parts.length(), false)
  let hear = value => if value is Moving(part) { heard[part] = true }
  hear(self.output)
  for i in self.parts.length()>..0 {
    if heard[i] {
      match self.parts[i] {
        Pitch | Held | Noise(_) | Decay(_) | Adsr(..) => ()
        Oscillator(_, pitch=a, bend=b)
        | Filter(_, a, cutoff=b, ..)
        | Sum(a, b)
        | Product(a, b) => {
          hear(a)
          hear(b)
        }
      }
    }
  }
  heard
}

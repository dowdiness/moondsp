///|
pub using @value {type ControlValue}

///|
/// A control the engine applies to a voice (ADR-0020 Decision 1). The set is
/// closed: text names a control only where it enters, in Mini's method names.
#derive(Eq, Debug)
pub(all) enum Control {
  /// MIDI note number. The scheduler sets it from a note's pitch at note-on;
  /// scores choose what to play with `@sound.Sound`, never with a control
  /// (ADR-0022).
  Note
  Gain
  Pan
  /// Send level to the shared reverb.
  ReverbSend
  /// Send level to the shared tempo-synced stereo delay.
  DelaySend
  /// Sidechain ducking depth triggered by kick onsets (0–1).
  Duck
  LowpassCutoff
  LowpassResonance
  HighpassCutoff
  HighpassResonance
  /// Seconds.
  Attack
  /// Seconds.
  Decay
  /// Level, 0 to 1.
  Sustain
  /// Seconds.
  Hold
  /// Where a sample starts, as a fraction of its waveform (0–1). Fixed at
  /// onset (ADR-0026 Decision 4).
  Begin
  /// Where a sample stops, as a fraction of its waveform (0–1). Fixed at
  /// onset.
  End
  /// A sample's playback-rate multiplier; a negative speed plays backwards.
  Speed
  /// Target sample playback duration in cycles (`.loopAt(cycles)`).
  /// Fixed at onset; the scheduler converts cycles to samples for the
  /// sampler pool.
  LoopCycles
  /// The number of the sample a sampler voice plays. Like `Note`, the
  /// scheduler sets it from the event's sound at note-on and no score method
  /// names it (ADR-0026 Decision 1).
  SampleNumber
  /// Whether a note's envelopes are open: 1 opens them and 0 closes them.
  /// The voice sets it at note-on and note-off; no score method names it.
  Gate
  /// A note's velocity, which a host's note-on sets; no score method names
  /// it.
  Velocity
  /// The fraction of an event's musical duration that sounds (0–1). Fixed at
  /// onset; the scheduler scales the event's end sample by it unless an
  /// explicit `Hold` overrides.
  GateRatio
  /// Seconds.
  Release
  /// Instrument-local onset-only parameter, identified by a non-negative index.
  OnsetParam(Int32)
  /// Instrument-local continuously-followed or shared-body live parameter,
  /// identified by a non-negative index.
  FollowParam(Int32)
}

///|
/// Whether this control is an instrument-local parameter rather than one of
/// the 23 built-in universal controls.
pub fn Control::is_instrument_param(self : Control) -> Bool {
  self is (OnsetParam(_) | FollowParam(_))
}

///|
/// The name text uses for this control.
pub fn Control::name(self : Control) -> String {
  match self {
    Note => "note"
    Gain => "gain"
    Pan => "pan"
    ReverbSend => "room"
    DelaySend => "delay"
    Duck => "duck"
    LowpassCutoff => "lpf"
    LowpassResonance => "lpf_resonance"
    HighpassCutoff => "hpf"
    HighpassResonance => "hpf_resonance"
    Attack => "attack"
    Decay => "decay"
    Sustain => "sustain"
    Hold => "hold"
    Begin => "begin"
    End => "end"
    Speed => "speed"
    LoopCycles => "loop_cycles"
    SampleNumber => "sample_number"
    Gate => "gate"
    Velocity => "velocity"
    GateRatio => "gate_ratio"
    Release => "release"
    OnsetParam(id) => "onset_param_\{id}"
    FollowParam(id) => "follow_param_\{id}"
  }
}

///|
pub impl Show for Control with fn output(self, logger) {
  logger.write_string(self.name())
}

///|
/// Maps keyed by `Control` hash its variant's position directly: a derived
/// hash runs the full `Hasher` and made those maps slower than `String`-keyed
/// ones on the pattern query path.

///|
/// Compact injective integer encoding used by compiled score bytecode and
/// hash tables: built-ins occupy 0..22; instrument-local parameters occupy
/// `1024 + id * 2` (onset) and `1024 + id * 2 + 1` (follow/live).
pub fn Control::encode(self : Control) -> Int32 {
  match self {
    Note => 0
    Gain => 1
    Pan => 2
    ReverbSend => 3
    DelaySend => 4
    Duck => 5
    LowpassCutoff => 6
    LowpassResonance => 7
    HighpassCutoff => 8
    HighpassResonance => 9
    Attack => 10
    Decay => 11
    Sustain => 12
    Hold => 13
    Begin => 14
    End => 15
    Speed => 16
    LoopCycles => 17
    SampleNumber => 18
    Gate => 19
    Velocity => 20
    GateRatio => 21
    Release => 22
    OnsetParam(id) => 1024 + id * 2
    FollowParam(id) => 1024 + id * 2 + 1
  }
}

///|
pub impl Hash for Control with fn hash(self) {
  self.encode()
}

///|
pub impl Hash for Control with fn hash_combine(self, hasher) {
  hasher.combine_int(Hash::hash(self))
}

///|
/// Every control, in declaration order. `Release` stays the last variant,
/// so its hash bounds this list (see the test).
pub fn Control::all() -> FixedArray[Control] {
  [
    Note,
    Gain,
    Pan,
    ReverbSend,
    DelaySend,
    Duck,
    LowpassCutoff,
    LowpassResonance,
    HighpassCutoff,
    HighpassResonance,
    Attack,
    Decay,
    Sustain,
    Hold,
    Begin,
    End,
    Speed,
    LoopCycles,
    SampleNumber,
    Gate,
    Velocity,
    GateRatio,
    Release,
  ]
}

///|
/// How nested occurrences of one control combine (ADR-0019, decision 8).
#derive(Eq, Debug)
pub(all) enum Nesting {
  /// The outer value replaces the inner one.
  Override
  /// The outer value multiplies the inner one.
  Multiply
}

///|
/// The name text uses for this rule.
pub fn Nesting::name(self : Nesting) -> String {
  match self {
    Override => "override"
    Multiply => "multiply"
  }
}

///|
/// This control's nesting rule; the only place that names one.
pub fn Control::nesting(self : Control) -> Nesting {
  match self {
    Gain | GateRatio => Multiply
    Note
    | Pan
    | ReverbSend
    | DelaySend
    | Duck
    | LowpassCutoff
    | LowpassResonance
    | HighpassCutoff
    | HighpassResonance
    | Attack
    | Decay
    | Sustain
    | Hold
    | Begin
    | End
    | Speed
    | LoopCycles
    | SampleNumber
    | Gate
    | Velocity
    | Release
    | OnsetParam(_)
    | FollowParam(_) => Override
  }
}

///|
/// Whether a sounding voice keeps following this control when its value
/// varies (ADR-0026 Decision 4); the only place that states it. A control
/// that does not follow keeps its onset value: moving where a sample starts
/// or stops, or which sample plays, would jump within or between waveforms;
/// the gate and the velocity belong to the note, not to a score value.
pub fn Control::follows(self : Control) -> Bool {
  match self {
    Begin
    | End
    | LoopCycles
    | SampleNumber
    | Gate
    | Velocity
    | GateRatio
    | OnsetParam(_) => false
    Note
    | Gain
    | Pan
    | ReverbSend
    | DelaySend
    | Duck
    | LowpassCutoff
    | LowpassResonance
    | HighpassCutoff
    | HighpassResonance
    | Attack
    | Decay
    | Sustain
    | Hold
    | Speed
    | Release
    | FollowParam(_) => true
  }
}

///|
/// The longest duration a seconds control (`attack`, `decay`, `hold`,
/// `release`) takes.
pub const MAX_SECONDS : Double = 86400.0

///|
const MAX_FINITE : Double = 1.7976931348623157e308

///|
/// The smallest positive `Double`.
const MIN_POSITIVE : Double = 4.9406564584124654e-324

///|
/// The least value in this control's domain. With `greatest`, the only place
/// that states a domain.
fn Control::least(self : Control) -> Double {
  match self {
    Attack
    | Decay
    | Hold
    | Release
    | ReverbSend
    | DelaySend
    | Duck
    | Begin
    | End
    | Sustain
    | SampleNumber
    | Gate
    | Velocity
    | GateRatio => 0.0
    LowpassCutoff
    | HighpassCutoff
    | LowpassResonance
    | HighpassResonance
    | LoopCycles => MIN_POSITIVE
    Note | Gain | Pan | Speed | OnsetParam(_) | FollowParam(_) => -MAX_FINITE
  }
}

///|
/// The greatest value in this control's domain.
fn Control::greatest(self : Control) -> Double {
  match self {
    Attack | Decay | Hold | Release => MAX_SECONDS
    ReverbSend
    | DelaySend
    | Duck
    | Begin
    | End
    | Sustain
    | Gate
    | Velocity
    | GateRatio => 1.0
    LowpassCutoff
    | HighpassCutoff
    | LowpassResonance
    | HighpassResonance
    | SampleNumber
    | Note
    | Gain
    | Pan
    | Speed
    | LoopCycles
    | OnsetParam(_)
    | FollowParam(_) => MAX_FINITE
  }
}

///|
/// Whether `value` lies in this control's domain. Mini checks it for the
/// keys it parses with a range. `NaN` is in no domain.
pub fn Control::admits(self : Control, value : Double) -> Bool {
  value >= self.least() &&
  value <= self.greatest() &&
  (!(self is (SampleNumber | Gate)) || value == value.floor())
}

///|
/// The documented range for controls whose documented range is narrower than
/// their admitted domain: `Gain` (0 to 1) and `Pan` (-1 to 1). Values outside
/// this range are still admitted, so Mini warns rather than refusing them.
pub fn Control::documented_range(self : Control) -> (Double, Double)? {
  match self {
    Gain => Some((0.0, 1.0))
    Pan => Some((-1.0, 1.0))
    Note
    | ReverbSend
    | DelaySend
    | Duck
    | LowpassCutoff
    | LowpassResonance
    | HighpassCutoff
    | HighpassResonance
    | Attack
    | Decay
    | Sustain
    | Hold
    | Begin
    | End
    | Speed
    | LoopCycles
    | SampleNumber
    | Gate
    | Velocity
    | GateRatio
    | Release
    | OnsetParam(_)
    | FollowParam(_) => None
  }
}

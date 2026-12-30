///|
pub using @value {type ControlValue}

///|
/// Number of instrument-local parameter indices that `Control::encode` can
/// represent (`0 ..< MAX_PARAM_INDICES`).
pub const MAX_PARAM_INDICES : Int32 = 1 << 20

///|
/// Maximum number of continuously-followed per-voice parameters
/// (`LocalParam::Follow`) supported per instrument, decoupled from the
/// built-in control count.
pub const MAX_FOLLOW_PARAMS : Int32 = 128

///|
/// An instrument's own declared parameter before it belongs to any sound bank.
/// Readonly enum: callers can pattern-match on `Onset` / `Follow`, while
/// construction goes through the range-checked constructors `LocalParam::onset`
/// and `LocalParam::follow` (`0 <= id < MAX_PARAM_INDICES`).
#derive(Eq, Debug)
pub enum LocalParam {
  /// An onset-only (or shared-body live) instrument parameter index
  /// (`0 <= id < MAX_PARAM_INDICES`).
  Onset(Int32)
  /// A continuously-followed per-voice instrument parameter index
  /// (`0 <= id < MAX_PARAM_INDICES`).
  Follow(Int32)
}

///|
/// Constructs an onset-only (or shared-body live) instrument parameter, or
/// `None` if `id` is outside `0 ..< MAX_PARAM_INDICES`.
pub fn LocalParam::onset(id : Int32) -> LocalParam? {
  if id >= 0 && id < MAX_PARAM_INDICES {
    Some(Onset(id))
  } else {
    None
  }
}

///|
/// Constructs a continuously-followed per-voice instrument parameter, or
/// `None` if `id` is outside `0 ..< MAX_PARAM_INDICES`.
pub fn LocalParam::follow(id : Int32) -> LocalParam? {
  if id >= 0 && id < MAX_PARAM_INDICES {
    Some(Follow(id))
  } else {
    None
  }
}

///|
/// The name text uses for this instrument-local parameter.
pub fn LocalParam::name(self : LocalParam) -> String {
  match self {
    Onset(id) => "onset_param_\{id}"
    Follow(id) => "follow_param_\{id}"
  }
}

///|
pub impl Show for LocalParam with fn output(self, logger) {
  logger.write_string(self.name())
}

///|
/// This parameter as a key inside an instrument's own patch.
pub fn LocalParam::to_patch(self : LocalParam) -> PatchControl {
  match self {
    Onset(id) => OnsetParam(id)
    Follow(id) => FollowParam(id)
  }
}

///|
/// This parameter as instrument number `instrument` has it in a sound bank.
pub fn LocalParam::in_bank(self : LocalParam, instrument : Int32) -> Control {
  match self {
    Onset(id) => OnsetParam(id, instrument~)
    Follow(id) => FollowParam(id, instrument~)
  }
}

///|
fn local_param_hash(param : LocalParam) -> Int32 {
  match param {
    Onset(id) => 1024 + id * 2
    Follow(id) => 1024 + id * 2 + 1
  }
}

///|
pub impl Hash for LocalParam with fn hash(self) {
  local_param_hash(self)
}

///|
pub impl Hash for LocalParam with fn hash_combine(self, hasher) {
  hasher.combine_int(Hash::hash(self))
}

///|
/// A control bound inside a voice patch before it belongs to any instrument in
/// a sound bank: one of the 25 built-in universal controls, or an instrument-
/// local parameter without a bank slot.
#derive(Eq, Debug)
pub(all) enum PatchControl {
  Note
  Gain
  Pan
  ReverbSend
  DelaySend
  Duck
  LowpassCutoff
  LowpassResonance
  HighpassCutoff
  HighpassResonance
  Attack
  Decay
  Sustain
  Hold
  Begin
  End
  Speed
  LoopCycles
  SampleNumber
  Gate
  Velocity
  GateRatio
  Release
  VibratoDepth
  VibratoRate
  /// An instrument's own onset-only (or shared-body live) parameter index.
  OnsetParam(Int32)
  /// An instrument's own continuously-followed per-voice parameter index.
  FollowParam(Int32)
}

///|
/// Whether this patch control is an instrument-local parameter rather than one
/// of the 23 built-in universal controls.
pub fn PatchControl::is_instrument_param(self : PatchControl) -> Bool {
  self is (OnsetParam(_) | FollowParam(_))
}

///|
/// This patch control as a bank control if it is one of the 23 built-in
/// universal controls, or `None` for an instrument-local parameter.
pub fn PatchControl::as_common(self : PatchControl) -> Control? {
  match self {
    OnsetParam(_) | FollowParam(_) => None
    _ => Some(self.in_bank(0))
  }
}

///|
/// The name text uses for this patch control.
pub fn PatchControl::name(self : PatchControl) -> String {
  self.in_bank(0).name()
}

///|
pub impl Show for PatchControl with fn output(self, logger) {
  logger.write_string(self.name())
}

///|
/// This patch control as instrument number `instrument` has it in a sound bank.
/// Built-in controls mean the same everywhere.
pub fn PatchControl::in_bank(
  self : PatchControl,
  instrument : Int32,
) -> Control {
  match self {
    Note => Note
    Gain => Gain
    Pan => Pan
    ReverbSend => ReverbSend
    DelaySend => DelaySend
    Duck => Duck
    LowpassCutoff => LowpassCutoff
    LowpassResonance => LowpassResonance
    HighpassCutoff => HighpassCutoff
    HighpassResonance => HighpassResonance
    Attack => Attack
    Decay => Decay
    Sustain => Sustain
    Hold => Hold
    Begin => Begin
    End => End
    Speed => Speed
    LoopCycles => LoopCycles
    SampleNumber => SampleNumber
    Gate => Gate
    Velocity => Velocity
    GateRatio => GateRatio
    Release => Release
    VibratoDepth => VibratoDepth
    VibratoRate => VibratoRate
    OnsetParam(id) => OnsetParam(id, instrument~)
    FollowParam(id) => FollowParam(id, instrument~)
  }
}

///|
/// Internal hash code for `PatchControl`. Intentionally not exposed as
/// `encode()` so compiled score bytecode can only ever encode bank-scoped
/// `Control` keys.
fn PatchControl::hash_code(self : PatchControl) -> Int32 {
  match self {
    OnsetParam(id) => 1024 + id * 2
    FollowParam(id) => 1024 + id * 2 + 1
    _ => self.in_bank(0).encode()
  }
}

///|
pub impl Hash for PatchControl with fn hash(self) {
  self.hash_code()
}

///|
pub impl Hash for PatchControl with fn hash_combine(self, hasher) {
  hasher.combine_int(Hash::hash(self))
}

///|
/// A control the engine applies to a voice in a sound bank (ADR-0020 Decision 1,
/// ADR-0049). The set of built-ins is closed: text names a control only where
/// it enters, in Mini's method names. Instrument-local parameters always carry
/// the bank slot number of their owning instrument.
#derive(Eq, Debug)
pub(all) enum Control {
  /// MIDI note number. The scheduler sets it from a note's pitch at note-on;
  /// scores choose what to play with `@palette.Sound`, never with a control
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
  VibratoDepth
  VibratoRate
  /// An instrument's own onset-only (or shared-body live) parameter: its
  /// non-negative index and the bank slot number of its owning instrument.
  OnsetParam(Int32, instrument~ : Int32)
  /// An instrument's own continuously-followed per-voice parameter, identified
  /// as `OnsetParam` is.
  FollowParam(Int32, instrument~ : Int32)
}

///|
/// Whether this control is an instrument-local parameter rather than one of
/// the 23 built-in universal controls.
pub fn Control::is_instrument_param(self : Control) -> Bool {
  self is (OnsetParam(_, ..) | FollowParam(_, ..))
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
    VibratoDepth => "vib"
    VibratoRate => "vib_rate"
    OnsetParam(id, ..) => "onset_param_\{id}"
    FollowParam(id, ..) => "follow_param_\{id}"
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
/// More than any sound bank's instruments (`0..60`).
const INSTRUMENT_POSITIONS : Int32 = 64

///|
fn param_position(id : Int32, instrument : Int32) -> Int32 {
  guard instrument >= 0 && instrument < INSTRUMENT_POSITIONS else {
    abort("instrument number out of range")
  }
  guard id >= 0 && id < MAX_PARAM_INDICES else {
    abort("parameter index out of range")
  }
  id * INSTRUMENT_POSITIONS + instrument
}

///|
/// Compact injective integer encoding used by compiled score bytecode and
/// hash tables: built-ins occupy 0..24; an instrument's parameter `id` occupies
/// `1024 + p * 2` (onset/body) or `1024 + p * 2 + 1` (follow), where `p` counts
/// every instrument's parameter `id` before any parameter `id + 1`.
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
    VibratoDepth => 23
    VibratoRate => 24
    OnsetParam(id, instrument~) => 1024 + param_position(id, instrument) * 2
    FollowParam(id, instrument~) =>
      1024 + param_position(id, instrument) * 2 + 1
  }
}

///|
/// Return the instrument slot (`0..63`) carried by an integer produced by
/// `Control::encode()`, or `-1` for a built-in common control (avoiding
/// `Option` allocation on the audio hot path).
pub fn Control::encoded_instrument(code : Int32) -> Int32 {
  if code < 1024 {
    -1
  } else {
    ((code - 1024) >> 1) & (INSTRUMENT_POSITIONS - 1)
  }
}

///|
/// Return the instrument-local dense slot (`0 ..< MAX_PARAM_INDICES * 2`) for
/// an encoded instrument parameter key (`code >= 1024`), or `-1` for a built-in
/// common control. `OnsetParam(id, ..)` maps to `id * 2` and
/// `FollowParam(id, ..)` maps to `id * 2 + 1`.
pub fn Control::encoded_local_slot(code : Int32) -> Int32 {
  if code < 1024 {
    -1
  } else {
    let off = code - 1024
    (off >> 7 << 1) | (off & 1)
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
let all_controls : ReadOnlyArray[Control] = [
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
  VibratoDepth,
  VibratoRate,
]

///|
/// Every built-in control, in declaration order. `VibratoRate` stays the last
/// variant, so its hash bounds this list (see the test).
pub fn Control::all() -> ReadOnlyArray[Control] {
  all_controls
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
    | VibratoDepth
    | VibratoRate
    | OnsetParam(_, ..)
    | FollowParam(_, ..) => Override
  }
}

///|
/// Nesting rule for an encoded control key; delegates to `Control::nesting`.
pub fn Control::nesting_encoded(code : Int32) -> Nesting {
  if code >= 0 && code < all_controls.length() {
    all_controls[code].nesting()
  } else {
    Override
  }
}

///|
/// Combine an outer value onto `current` using the nesting rule of an encoded
/// control key.
pub fn Control::apply_encoded(
  code : Int32,
  current~ : ControlValue,
  outer~ : ControlValue,
) -> ControlValue {
  match Control::nesting_encoded(code) {
    Multiply => current * outer
    Override => outer.or_else(current)
  }
}

///|
/// Whether this control is about sound and not about notes. It then acts on what stands
/// before it: after an effect of the text it is about the whole, not about each note
/// (docs/plans/2026-12-28-sounds-after-a-phrase.md, rules 3 and 4).
pub fn Control::is_about_sound(self : Control) -> Bool {
  match self {
    Gain
    | Pan
    | ReverbSend
    | DelaySend
    | Duck
    | LowpassCutoff
    | LowpassResonance
    | HighpassCutoff
    | HighpassResonance => true
    Note
    | Attack
    | Decay
    | Sustain
    | Hold
    | Release
    | Begin
    | End
    | Speed
    | LoopCycles
    | SampleNumber
    | Gate
    | Velocity
    | GateRatio
    | VibratoDepth
    | VibratoRate
    | OnsetParam(_, ..)
    | FollowParam(_, ..) => false
  }
}

///|
/// The same of an encoded control key.
pub fn Control::is_encoded_about_sound(code : Int32) -> Bool {
  code >= 0 &&
  code < all_controls.length() &&
  all_controls[code].is_about_sound()
}

///|
/// Whether a sounding voice keeps following this control when its value
/// varies (ADR-0026 Decision 4); the only place that states it. A control
/// that does not follow keeps its onset value: moving where a sample starts
/// or stops, or which sample plays, would jump within or between waveforms;
/// the gate and the velocity belong to the note, not to a score value. An envelope
/// is the shape of one note, which is chosen when it starts (ADR-0056 Decision 5).
pub fn Control::follows(self : Control) -> Bool {
  match self {
    Begin
    | End
    | LoopCycles
    | SampleNumber
    | Gate
    | Velocity
    | GateRatio
    | Attack
    | Decay
    | Sustain
    | Hold
    | Release
    | OnsetParam(_, ..) => false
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
    | Speed
    | VibratoDepth
    | VibratoRate
    | FollowParam(_, ..) => true
  }
}

///|
/// The longest duration a seconds control (`attack`, `decay`, `hold`,
/// `release`) takes. An envelope counts its samples, and an hour of them can be
/// counted at any rate a player has.
pub const MAX_SECONDS : Double = 3600.0

///|
/// The least resonance (Q) a filter control takes, as a filter does.
pub const MIN_RESONANCE : Double = 0.0001

///|
/// The greatest resonance (Q) a filter control takes, as a filter does.
pub const MAX_RESONANCE : Double = 1000.0

///|
/// Greatest vibrato depth in semitones.
pub const MAX_VIBRATO_DEPTH : Double = 12.0

///|
/// Greatest vibrato LFO rate in Hz.
pub const MAX_VIBRATO_RATE : Double = 40.0

///|
/// Default vibrato LFO rate in Hz when `.vib(depth)` omits a rate.
pub const DEFAULT_VIBRATO_RATE : Double = 5.5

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
    | GateRatio
    | VibratoDepth
    | Gain => 0.0
    Pan => -1.0
    LowpassCutoff | HighpassCutoff | LoopCycles | VibratoRate => MIN_POSITIVE
    LowpassResonance | HighpassResonance => MIN_RESONANCE
    Note | Speed | OnsetParam(_, ..) | FollowParam(_, ..) => -MAX_FINITE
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
    | GateRatio
    | Pan => 1.0
    LowpassResonance | HighpassResonance => MAX_RESONANCE
    VibratoDepth => MAX_VIBRATO_DEPTH
    VibratoRate => MAX_VIBRATO_RATE
    LowpassCutoff
    | HighpassCutoff
    | SampleNumber
    | Note
    | Gain
    | Speed
    | LoopCycles
    | OnsetParam(_, ..)
    | FollowParam(_, ..) => MAX_FINITE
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
/// The numbers in this control's domain as an author reads them, such as
/// `from 0 to 1`, `from 0 up` or `above 0`. `None` when every finite number is in it.
pub fn Control::domain_text(self : Control) -> String? {
  let least = self.least()
  let greatest = self.greatest()
  let has_greatest = greatest < MAX_FINITE
  if least == -MAX_FINITE && !has_greatest {
    None
  } else if least == MIN_POSITIVE && !has_greatest {
    Some("above 0")
  } else if least == MIN_POSITIVE && has_greatest {
    Some("above 0 to \{greatest}")
  } else if has_greatest {
    Some("from \{least} to \{greatest}")
  } else {
    Some("from \{least} up")
  }
}

///|
/// The value at `unit` on the line from `low` at 0 to `high` at 1: how a
/// signal's `.range(low, high)` reads, both where it is compiled and where it
/// plays. It is exactly `high` at 1, and rounding never takes it past `high`
/// before 1. `high - low` must be finite; a `NaN` stays `NaN`.
pub fn interpolate(low : Double, high : Double, unit : Double) -> Double {
  let value = low + (high - low) * unit
  let is_past = if low <= high { value > high } else { value < high }
  if unit == 1.0 || (unit < 1.0 && is_past) {
    high
  } else {
    value
  }
}

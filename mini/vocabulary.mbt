// The names a score writes, one closed enum per position (ADR-0023). Each
// `all()` is the only expression that constructs its enum's cases, so a case
// missing from it fails `moon check --deny-warn` as an unused constructor;
// `parse_vocab` reads a name only through `all()`.

///|
/// The names a score can write in one position, and what each one takes. Only
/// an enum that covers a whole position implements it.
priv trait Vocab {
  fn position() -> Position
  fn all() -> Array[Self]
  fn name(Self) -> String
  fn signature(Self) -> Signature
}

///|
fn[T : Vocab] parse_vocab(name : String) -> T? {
  T::all().iter().find_first(item => item.name() == name)
}

///|
fn[T : Vocab] calls_for(items : Array[T]) -> Array[Call] {
  [
    for item in items => item.signature().call(item.name(), T::position())
  ]
}

///|
/// A declaration before the score's body, ending in `;`.
priv enum Declaration {
  Bpm
  Delay
  Master
}

///|
impl Vocab for Declaration with fn position() {
  Declaration
}

///|
impl Vocab for Declaration with fn all() {
  [Bpm, Delay, Master]
}

///|
impl Vocab for Declaration with fn name(self) {
  match self {
    Bpm => "bpm"
    Delay => "delay"
    Master => "master"
  }
}

///|
extend Declaration with Vocab::{all}

///|
/// A score's body that arranges sections, in place of a pattern.
priv enum Arrangement {
  Song
}

///|
impl Vocab for Arrangement with fn position() {
  Arrangement
}

///|
impl Vocab for Arrangement with fn all() {
  [Song]
}

///|
impl Vocab for Arrangement with fn name(self) {
  match self {
    Song => "song"
  }
}

///|
extend Arrangement with Vocab::{all}

///|
/// A call that writes a pattern: a quoted literal, silence, or a stack.
priv enum PatternCall {
  Literal(MiniLiteral)
  Silence
  Stack
}

///|
impl Vocab for PatternCall with fn position() {
  Pattern
}

///|
impl Vocab for PatternCall with fn all() {
  [Literal(Sound), Literal(Note), Literal(Chord), Silence, Stack]
}

///|
impl Vocab for PatternCall with fn name(self) {
  match self {
    Literal(Sound) => "s"
    Literal(Note) => "note"
    Literal(Chord) => "chord"
    Silence => "silence"
    Stack => "stack"
  }
}

///|
extend PatternCall with Vocab::{all, name}

///|
/// How the call opens, for messages that list the calls.
fn PatternCall::opening(self : PatternCall) -> String {
  match self {
    Silence => "silence()"
    Literal(_) | Stack => "\{self.name()}("
  }
}

///|
/// An item inside `song(…)`.
priv enum SongItem {
  Bpm
  Section
  Part
  PartId
  Fill
}

///|
impl Vocab for SongItem with fn position() {
  SongItem
}

///|
impl Vocab for SongItem with fn all() {
  [Bpm, Section, Part, PartId, Fill]
}

///|
impl Vocab for SongItem with fn name(self) {
  match self {
    Bpm => "bpm"
    Section => "section"
    Part => "part"
    PartId => "part_id"
    Fill => "fill"
  }
}

///|
extend SongItem with Vocab::{all, name}

///|
/// A method after `song(…)`.
priv enum ArrangementMethod {
  Repeat
}

///|
impl Vocab for ArrangementMethod with fn position() {
  AfterSong
}

///|
impl Vocab for ArrangementMethod with fn all() {
  [Repeat]
}

///|
impl Vocab for ArrangementMethod with fn name(self) {
  match self {
    Repeat => "repeat"
  }
}

///|
extend ArrangementMethod with Vocab::{all, name}

///|
/// A pattern-to-pattern transform method, valid both after a pattern and as a
/// transform callback inside `every(n, …)` or `jux(…)`.
priv enum TransformMethod {
  Fast
  Slow
  Late
  Early
  FadeIn
  FadeOut
  Gate
  Rev
  Iter
  LoopCycle
  Scramble
  Ply
  Transpose
  DegradeBy
  Lpf
  Hpf
  Attack
  Hold
  Decay
  Sustain
  Release
  Gain
  Pan
  Room
  Delay
  Duck
  Param
  /// `begin`, `end` and `speed`, which slice and pace samples (ADR-0026).
  Begin
  End
  Speed
  Slice
  LoopAt
  Every
  Jux
  Off
  Superimpose
}

///|
impl Vocab for TransformMethod with fn position() {
  Callback
}

///|
impl Vocab for TransformMethod with fn all() {
  [
    Fast,
    Slow,
    Late,
    Early,
    FadeIn,
    FadeOut,
    Gate,
    Rev,
    Iter,
    LoopCycle,
    Scramble,
    Ply,
    Transpose,
    DegradeBy,
    Lpf,
    Hpf,
    Attack,
    Hold,
    Decay,
    Sustain,
    Release,
    Gain,
    Pan,
    Room,
    Delay,
    Duck,
    Param,
    Begin,
    End,
    Speed,
    Slice,
    LoopAt,
    Every,
    Jux,
    Off,
    Superimpose,
  ]
}

///|
impl Vocab for TransformMethod with fn name(self) {
  match self {
    Fast => "fast"
    Slow => "slow"
    Late => "late"
    Early => "early"
    FadeIn => "fadeIn"
    FadeOut => "fadeOut"
    Gate => "gate"
    Rev => "rev"
    Iter => "iter"
    LoopCycle => "loopCycle"
    Scramble => "scramble"
    Ply => "ply"
    Transpose => "transpose"
    DegradeBy => "degradeBy"
    Lpf => "lpf"
    Hpf => "hpf"
    Attack => "attack"
    Hold => "hold"
    Decay => "decay"
    Sustain => "sustain"
    Release => "release"
    Gain => "gain"
    Pan => "pan"
    Room => "room"
    Delay => "delay"
    Duck => "duck"
    Param => "param"
    Begin => "begin"
    End => "end"
    Speed => "speed"
    Slice => "slice"
    LoopAt => "loopAt"
    Every => "every"
    Jux => "jux"
    Off => "off"
    Superimpose => "superimpose"
  }
}

///|
extend TransformMethod with Vocab::{all, name, signature}

///|
/// The controls that the method's arguments set, in their order.
fn TransformMethod::controls(self : TransformMethod) -> Array[@control.Control] {
  match self {
    Lpf => [LowpassCutoff, LowpassResonance]
    Hpf => [HighpassCutoff, HighpassResonance]
    Attack => [Attack]
    Hold => [Hold]
    Decay => [Decay]
    Sustain => [Sustain]
    Release => [Release]
    Gate => [GateRatio]
    Gain => [Gain]
    Pan => [Pan]
    Room => [ReverbSend]
    Delay => [DelaySend]
    Duck => [Duck]
    Begin => [Begin]
    End => [End]
    Speed => [Speed]
    LoopAt => [LoopCycles]
    Fast
    | Slow
    | Late
    | Early
    | FadeIn
    | FadeOut
    | Rev
    | Iter
    | LoopCycle
    | Scramble
    | Ply
    | Transpose
    | DegradeBy
    | Param
    | Slice
    | Every
    | Jux
    | Off
    | Superimpose => []
  }
}

///|
/// The method that sets `key`, if one does.
fn TransformMethod::setting(key : @control.Control) -> TransformMethod? {
  TransformMethod::all()
  .iter()
  .find_first(called => called.controls().contains(key))
}

///|
/// A voicing constraint or voice-leading method on a chord progression.
priv enum ChordMethod {
  Range
  Spacing
  Top
  Bass
  VoiceLead
}

///|
fn ChordMethod::all() -> Array[ChordMethod] {
  [Range, Spacing, Top, Bass, VoiceLead]
}

///|
fn ChordMethod::name(self : ChordMethod) -> String {
  match self {
    Range => "range"
    Spacing => "spacing"
    Top => "top"
    Bass => "bass"
    VoiceLead => "voiceLead"
  }
}

///|
/// A method after a pattern: a pattern transform, a chord voicing method, or `.s("…")`.
priv enum Method {
  Transform(TransformMethod)
  Chord(ChordMethod)
  /// `.s("…")`, which chooses the sound of the notes before it.
  Instrument
}

///|
impl Vocab for Method with fn position() {
  AfterPattern
}

///|
impl Vocab for Method with fn all() {
  [
    ..TransformMethod::all().map(m => Method::Transform(m)),
    ..ChordMethod::all().map(m => Method::Chord(m)),
    Instrument,
  ]
}

///|
impl Vocab for Method with fn name(self) {
  match self {
    Transform(transform) => transform.name()
    Chord(chord) => chord.name()
    Instrument => "s"
  }
}

///|
extend Method with Vocab::{all, name}

///|
/// A method after a signal.
priv enum SignalMethod {
  Range
  Fast
  Slow
}

///|
impl Vocab for SignalMethod with fn position() {
  AfterSignal
}

///|
impl Vocab for SignalMethod with fn all() {
  [Range, Fast, Slow]
}

///|
impl Vocab for SignalMethod with fn name(self) {
  match self {
    Range => "range"
    Fast => "fast"
    Slow => "slow"
  }
}

///|
extend SignalMethod with Vocab::{all, name}

///|
/// One insertion, deletion, substitution, or adjacent transposition in an identifier.
fn one_typo_apart(a : String, b : String) -> Bool {
  if a.length() > b.length() {
    return one_typo_apart(b, a)
  }
  if b.length() - a.length() > 1 {
    return false
  }
  let mut i = 0
  while i < a.length() && a[i] == b[i] {
    i += 1
  }
  if a.length() < b.length() {
    return a[i:] == b[i + 1:]
  }
  if i == a.length() {
    return false
  }
  a[i + 1:] == b[i + 1:] ||
  (
    i + 1 < a.length() &&
    a[i] == b[i + 1] &&
    a[i + 1] == b[i] &&
    a[i + 2:] == b[i + 2:]
  )
}

///|
fn method_hint(name : String, candidates : Array[String]) -> String? {
  guard !name.is_empty() else { return None }
  let mut hint = None
  for candidate in candidates {
    if one_typo_apart(name, candidate) {
      if hint is Some(_) {
        return None
      }
      hint = Some("did you mean '.\{candidate}'?")
    }
  }
  hint
}

///|
/// Whether a `let` binding may not take `name`: `let` and every call that can
/// stand where a binding's name is read.
fn is_reserved_name(name : String) -> Bool {
  name == "let" ||
  (parse_vocab(name) : Declaration?) is Some(_) ||
  (parse_vocab(name) : Arrangement?) is Some(_) ||
  (parse_vocab(name) : PatternCall?) is Some(_)
}

///|
/// `items` as an English list: `a, b, or c`.
fn or_list(items : Array[String]) -> String {
  match items.length() {
    0 => ""
    1 => items[0]
    2 => "\{items[0]} or \{items[1]}"
    n => items[:n - 1].join(", ") + ", or " + items[n - 1]
  }
}

///|
/// The call at the cursor in the position whose calls `C` names: an
/// identifier naming one, directly followed by `(`. Consumes the name and
/// the `(` only when it returns a call.
fn[C : Vocab] Parser::read_call(self : Parser) -> C? {
  let start = self.pos
  let name = self.read_ident()
  if parse_vocab(name) is Some(call) &&
    !self.at_end() &&
    self.input[self.pos] == '(' {
    self.pos += 1
    Some(call)
  } else {
    self.pos = start
    None
  }
}

///|
/// Where a call is written.
pub enum Position {
  Declaration
  Arrangement
  Pattern
  SongItem
  AfterSong
  AfterPattern
  Callback
  AfterSignal
}

///|
pub impl ToJson for Position with fn to_json(self) {
  let name = match self {
    Declaration => "declaration"
    Arrangement => "arrangement"
    Pattern => "pattern"
    SongItem => "song-item"
    AfterSong => "after-song"
    AfterPattern => "after-pattern"
    Callback => "callback"
    AfterSignal => "after-signal"
  }
  Json(name)
}

///|
/// What completion offers in an argument. `Number` and `Text` offer nothing:
/// a number or length, and a quoted name or notation.
pub enum ArgumentKind {
  Sounds
  Callback
  Control
  Pattern
  SongItem
  Number
  Text
}

///|
pub impl ToJson for ArgumentKind with fn to_json(self) {
  let name = match self {
    Sounds => "sounds"
    Callback => "callback"
    Control => "control"
    Pattern => "pattern"
    SongItem => "song-item"
    Number => "number"
    Text => "text"
  }
  Json(name)
}

///|
pub struct Argument {
  name : String
  kind : ArgumentKind
}

///|
pub impl ToJson for Argument with fn to_json(self) {
  { "name": Json(self.name), "kind": ToJson::to_json(self.kind) }
}

///|
/// A name written with arguments: its required arguments, then its optional
/// ones, then any number of `repeated` ones.
pub struct Call {
  name : String
  position : Position
  description : String
  required : Array[Argument]
  optional : Array[Argument]
  repeated : Argument?
}

///|
pub impl ToJson for Call with fn to_json(self) {
  {
    "name": Json(self.name),
    "position": ToJson::to_json(self.position),
    "description": Json(self.description),
    "required": ToJson::to_json(self.required),
    "optional": ToJson::to_json(self.optional),
    "repeated": match self.repeated {
      Some(argument) => ToJson::to_json(argument)
      None => Json::null()
    },
  }
}

///|
/// A name written on its own.
pub struct Term {
  name : String
  description : String
}

///|
pub impl ToJson for Term with fn to_json(self) {
  { "name": Json(self.name), "description": Json(self.description) }
}

///|
/// A sound `s("…")` and `.s("…")` accept.
pub struct SoundTerm {
  name : String
  description : String
  source : SoundSource
}

///|
/// Where a sound comes from, for an editor that plays it alone.
pub enum SoundSource {
  Instrument
  /// A built-in sample that is computed.
  Generated
  /// A built-in recording.
  Recorded
  /// A recording of the project.
  Local
}

///|
pub impl ToJson for SoundTerm with fn to_json(self) {
  let source = match self.source {
    Instrument => "instrument"
    Generated => "generated"
    Recorded => "recorded"
    Local => "local"
  }
  {
    "name": Json(self.name),
    "description": Json(self.description),
    "source": Json(source),
  }
}

///|
/// Every name a score writes outside the notation in strings (ADR-0023).
pub struct Vocabulary {
  sounds : Array[SoundTerm]
  /// What a note plays without `.s`.
  default_sound : String
  signals : Array[Term]
  calls : Array[Call]
}

///|
pub impl ToJson for Vocabulary with fn to_json(self) {
  {
    "sounds": ToJson::to_json(self.sounds),
    "defaultSound": Json(self.default_sound),
    "signals": ToJson::to_json(self.signals),
    "calls": ToJson::to_json(self.calls),
  }
}

///|
pub fn vocabulary(
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> Vocabulary {
  let standard = @sound.Catalog::standard()
  {
    sounds: [
      ..catalog
      .instruments()
      .filter(instrument => catalog.names(instrument.sound))
      .map(instrument => SoundTerm::{
        name: instrument.sound.name(),
        description: instrument.description.unwrap_or("host instrument"),
        source: Instrument,
      }),
      ..catalog
      .samples()
      .filter(sample => catalog.names(sample.sound))
      .map(sample => SoundTerm::{
        name: sample.sound.name(),
        description: sample.description.unwrap_or(
          "local recording, MIDI \{sample.sound.root.midi}",
        ),
        source: match sample.waveform {
          Generated(_) => Generated
          Recorded if standard.contains(sample.sound) => Recorded
          Recorded => Local
        },
      }),
    ],
    default_sound: catalog.default_sound().name(),
    signals: @score.SignalShape::all().map(shape => {
      name: shape.name(),
      description: signal_shape_description(shape),
    }),
    calls: [
      ..calls_for(Declaration::all()),
      ..calls_for(Arrangement::all()),
      ..calls_for(PatternCall::all()),
      ..calls_for(SongItem::all()),
      ..calls_for(ArrangementMethod::all()),
      ..calls_for(Method::all()),
      ..calls_for(TransformMethod::all()),
      ..calls_for(SignalMethod::all()),
    ],
  }
}

///|
fn argument(name : String, kind : ArgumentKind) -> Argument {
  { name, kind, }
}

///|
/// What a call does and the arguments it takes.
priv struct Signature {
  description : String
  required : Array[Argument]
  optional : Array[Argument]
  repeated : Argument?
}

///|
fn signature(
  description : String,
  required~ : Array[Argument] = [],
  optional~ : Array[Argument] = [],
  repeated? : Argument,
) -> Signature {
  { description, required, optional, repeated, }
}

///|
fn Signature::call(
  self : Signature,
  name : String,
  position : Position,
) -> Call {
  {
    name,
    position,
    description: self.description,
    required: self.required,
    optional: self.optional,
    repeated: self.repeated,
  }
}

///|
impl Vocab for Declaration with fn signature(self) {
  match self {
    Bpm =>
      signature("beats per minute, 4 beats per cycle; default 120", required=[
        argument("tempo", Number),
      ])
    Delay =>
      signature(
        "shared stereo delay in beats (default 0.75, 1, 0.42, 0.35)",
        required=[argument("left_beats", Number)],
        optional=[
          argument("right_beats", Number),
          argument("feedback", Number),
          argument("damping", Number),
        ],
      )
    Master =>
      signature(
        "master bus soft-clipper drive and bus compressor glue (0..1; default off)",
        required=[argument("drive", Number)],
        optional=[argument("compression", Number)],
      )
  }
}

///|
impl Vocab for Arrangement with fn signature(self) {
  match self {
    Song =>
      signature(
        "finite arrangement",
        required=[argument("item", SongItem)],
        repeated=argument("item", SongItem),
      )
  }
}

///|
impl Vocab for PatternCall with fn signature(self) {
  match self {
    Literal(Sound) =>
      signature("sounds, each at its own pitch", required=[
        argument("sounds", Sounds),
      ])
    Literal(Note) =>
      signature("MIDI numbers or note names", required=[argument("notes", Text)])
    Literal(Chord) =>
      signature("chord names", required=[argument("chords", Text)])
    Silence => signature("silent pattern")
    Stack =>
      signature(
        "combine layers",
        required=[argument("pattern", Pattern)],
        repeated=argument("pattern", Pattern),
      )
  }
}

///|
impl Vocab for SongItem with fn signature(self) {
  match self {
    Bpm =>
      signature("the song's beats per minute", required=[
        argument("tempo", Number),
      ])
    Section =>
      signature("a named pattern that plays for a length in cycles", required=[
        argument("name", Text),
        argument("length", Number),
        argument("pattern", Pattern),
      ])
    Part =>
      signature(
        "play a section, after the previous part or from a start",
        required=[argument("name", Text), argument("section", Text)],
        optional=[argument("start", Number)],
      )
    PartId =>
      signature(
        "a part with a stable occurrence id",
        required=[
          argument("id", Text),
          argument("name", Text),
          argument("section", Text),
        ],
        optional=[argument("start", Number)],
      )
    Fill =>
      signature("play a section in the gaps between parts", required=[
        argument("prefix", Text),
        argument("section", Text),
      ])
  }
}

///|
impl Vocab for ArrangementMethod with fn signature(self) {
  match self {
    Repeat => signature("repeat an arranged song")
  }
}

///|
impl Vocab for TransformMethod with fn signature(self) {
  let control = (description : String) => {
    signature(description, required=[argument("value", Control)])
  }
  let filter = (description : String) => {
    signature(description, required=[argument("cutoff", Control)], optional=[
      argument("resonance", Control),
    ])
  }
  match self {
    Fast => signature("n× faster", required=[argument("factor", Number)])
    Slow => signature("n× slower", required=[argument("factor", Number)])
    Late =>
      signature("delay by offset cycles (decimal or fraction)", required=[
        argument("offset", Number),
      ])
    Early =>
      signature("advance by offset cycles (decimal or fraction)", required=[
        argument("offset", Number),
      ])
    FadeIn =>
      signature("fade up from silence over n cycles", required=[
        argument("cycles", Number),
      ])
    FadeOut =>
      signature("fade to silence over n cycles, then stay silent", required=[
        argument("cycles", Number),
      ])
    Gate =>
      signature("audible fraction of each step (0–1)", required=[
        argument("fraction", Number),
      ])
    Rev => signature("reverse")
    Iter =>
      signature("rotate pattern left by 1/n cycle each cycle", required=[
        argument("n", Number),
      ])
    LoopCycle =>
      signature(
        "loop one cycle, or several in a row, starting at cycle start; the first cycle is 0",
        required=[argument("start", Number)],
        optional=[argument("cycles", Number)],
      )
    Scramble =>
      signature(
        "replace each of n slots with a random one, with probability p (default 1)",
        required=[argument("n", Number)],
        optional=[argument("p", Number), argument("seed", Number)],
      )
    Ply =>
      signature("repeat each event n times inside its original span", required=[
        argument("n", Number),
      ])
    Transpose =>
      signature("shift pitches by n integer semitones", required=[
        argument("n", Number),
      ])
    DegradeBy =>
      signature("drop with probability p (0–1)", required=[
        argument("p", Number),
      ])
    Lpf => filter("low-pass cutoff and optional resonance (Q)")
    Hpf => filter("high-pass cutoff and optional resonance (Q)")
    Attack => control("note fade-in, seconds")
    Hold => control("hold after attack, seconds")
    Decay => control("fall after attack and hold, seconds")
    Sustain => control("level after the fall (0–1)")
    Release => control("note fade-out, seconds")
    Gain => control("voice level")
    Pan => control("stereo position (0 left, 1 right)")
    Room => control("send to shared room (0–1)")
    Delay => control("send to shared stereo delay (0–1)")
    Duck => control("sidechain ducking depth triggered by kick (0–1)")
    Param =>
      signature("set a named instrument control", required=[
        argument("name", Text),
        argument("value", Control),
      ])
    Begin => control("where a sample starts (0–1), fixed at onset")
    End => control("where a sample stops (0–1), fixed at onset")
    Speed => control("sample playback rate; negative plays backwards")
    Slice =>
      signature("slice a sample into n equal parts and sequence them", required=[
        argument("n", Number),
        argument("pattern", Text),
      ])
    LoopAt =>
      signature("fit a sample to n cycles and slow by n", required=[
        argument("cycles", Number),
      ])
    Every =>
      signature("apply f every nth cycle", required=[
        argument("n", Number),
        argument("f", Callback),
      ])
    Jux =>
      signature("split stereo, apply f to right", required=[
        argument("f", Callback),
      ])
    Off =>
      signature("layer f delayed by offset cycles", required=[
        argument("offset", Number),
        argument("f", Callback),
      ])
    Superimpose =>
      signature("layer f on top of the original", required=[
        argument("f", Callback),
      ])
  }
}

///|
fn ChordMethod::signature(self : ChordMethod) -> Signature {
  match self {
    Range =>
      signature("constrain chord voicings to a pitch range (e.g. \"C3 D5\")", required=[
        argument("bounds", Text),
      ])
    Spacing =>
      signature("choose chord spacing (\"close\" or \"drop2\")", required=[
        argument("spacing", Text),
      ])
    Top =>
      signature("constrain the highest chord tone (e.g. \"D4\" or \"D\")", required=[
        argument("pitch", Text),
      ])
    Bass =>
      signature("constrain the lowest chord tone (\"root\" or pitch class)", required=[
        argument("bass", Text),
      ])
    VoiceLead =>
      signature(
        "voice-lead consecutive chords (\"nearest\" or \"common\"; default \"nearest\")",
        optional=[argument("mode", Text)],
      )
  }
}

///|
impl Vocab for Method with fn signature(self) {
  match self {
    Transform(transform) => transform.signature()
    Chord(chord) => chord.signature()
    Instrument =>
      signature("play the notes before it with other sounds", required=[
        argument("sounds", Sounds),
      ])
  }
}

///|
impl Vocab for SignalMethod with fn signature(self) {
  match self {
    Range =>
      signature("map 0→from, 1→to", required=[
        argument("from", Number),
        argument("to", Number),
      ])
    Fast => signature("n× faster", required=[argument("factor", Number)])
    Slow => signature("n× slower", required=[argument("factor", Number)])
  }
}

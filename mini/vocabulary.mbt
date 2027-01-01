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
fn[T : Vocab] call_of(item : T) -> Call {
  item.signature().call(item.name(), T::position())
}

///|
fn[T : Vocab] calls_for(items : Array[T]) -> Array[Call] {
  items.map(call_of)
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
/// A call that writes a pattern: a quoted literal, silence, a stack, or patterns in turn.
priv enum PatternCall {
  Literal(MiniLiteral)
  Silence
  Stack
  Cat
}

///|
impl Vocab for PatternCall with fn position() {
  Pattern
}

///|
impl Vocab for PatternCall with fn all() {
  [Literal(Sound), Literal(Note), Literal(Chord), Silence, Stack, Cat]
}

///|
impl Vocab for PatternCall with fn name(self) {
  match self {
    Literal(Sound) => "s"
    Literal(Note) => "note"
    Literal(Chord) => "chord"
    Silence => "silence"
    Stack => "stack"
    Cat => "cat"
  }
}

///|
extend PatternCall with Vocab::{all, name}

///|
/// How the call opens, for messages that list the calls.
fn PatternCall::opening(self : PatternCall) -> String {
  match self {
    Silence => "silence()"
    Literal(_) | Stack | Cat => "\{self.name()}("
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
extend ArrangementMethod with Vocab::{all}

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
  Vib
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
  Struct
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
    Vib,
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
    Struct,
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
    Vib => "vib"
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
    Struct => "struct"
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
    Vib => [VibratoDepth, VibratoRate]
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
    | Struct
    | Every
    | Jux
    | Off
    | Superimpose => []
  }
}

///|
/// A voicing constraint or voice-leading method on a chord progression.
priv enum ChordMethod {
  Range
  Spacing
  Top
  Bass
  Rootless
  VoiceLead
  Arp
  Bassline
}

///|
fn ChordMethod::all() -> Array[ChordMethod] {
  [Range, Spacing, Top, Bass, Rootless, VoiceLead, Arp, Bassline]
}

///|
fn ChordMethod::name(self : ChordMethod) -> String {
  match self {
    Range => "range"
    Spacing => "spacing"
    Top => "top"
    Bass => "bass"
    Rootless => "rootless"
    VoiceLead => "voiceLead"
    Arp => "arp"
    Bassline => "bassline"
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
extend Method with Vocab::{all}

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
#derive(Eq, Debug)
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
#derive(Eq, Debug)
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
#derive(Eq, Debug)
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
#derive(Eq, Debug)
pub struct Call {
  name : String
  position : Position
  description : String
  required : Array[Argument]
  optional : Array[Argument]
  repeated : Argument?
  /// A score that uses it. A name that the text of a score gives has none.
  example : String?
}

///|
/// The name as a score writes it, with the dot before a method.
pub fn Call::written_name(self : Call) -> String {
  match self.position {
    AfterSong | AfterPattern | AfterSignal => ".\{self.name}"
    Declaration | Arrangement | Pattern | SongItem | Callback => self.name
  }
}

///|
/// How the call is written: `?` marks what may be left out, and `…` more of the
/// same.
pub fn Call::form(self : Call) -> String {
  let slot = (argument : Argument) => {
    match argument.kind {
      Sounds | Text => "\"\{argument.name}\""
      _ => argument.name
    }
  }
  let slots = [
    ..self.required.map(slot),
    ..self.optional.map(argument => "\{slot(argument)}?"),
    ..self.repeated.iter().map(_ => "…"),
  ]
  let end = if self.position is Declaration { ";" } else { "" }
  "\{self.written_name()}(\{slots.join(", ")})\{end}"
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
  /// An instrument that is written above the score.
  Written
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
    Written => "written"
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
/// The names of the language, of `catalog`, and of what is written above the score.
pub fn vocabulary(
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> Vocabulary {
  {
    sounds: [
      ..catalog
      .instruments()
      .filter(instrument => catalog.names(instrument.sound))
      .map(instrument => SoundTerm::{
        name: instrument.sound.name(),
        description: match instrument.description {
          Some(description) => description
          None if instrument.origin is Text => "a sound of this score"
          None => "host instrument"
        },
        source: if instrument.origin is Text {
          Written
        } else {
          Instrument
        },
      }),
      ..catalog
      .samples()
      .filter(sample => catalog.names(sample.sound))
      .map(sample => SoundTerm::{
        name: sample.sound.name(),
        description: sample.summary(),
        source: match sample.waveform {
          Generated(_) => Generated
          Bundled => Recorded
          External | File(_) => Local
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
      ..calls_with_own(catalog, Method::all()),
      ..calls_with_own(catalog, TransformMethod::all()),
      ..calls_for(SignalMethod::all()),
    ],
  }
}

///|
fn argument(name : String, kind : ArgumentKind) -> Argument {
  { name, kind, }
}

///|
/// What a call is for, the arguments it takes, and a score that uses it. The
/// description is in the words of someone who makes music: it is also where an
/// unknown name is looked up.
priv struct Signature {
  description : String
  example : String
  required : Array[Argument]
  optional : Array[Argument]
  repeated : Argument?
}

///|
fn signature(
  description : String,
  example~ : String,
  required~ : Array[Argument] = [],
  optional~ : Array[Argument] = [],
  repeated? : Argument,
) -> Signature {
  { description, example, required, optional, repeated, }
}

///|
fn Signature::call(
  self : Signature,
  name : String,
  position : Position,
) -> Call {
  let { description, example, required, optional, repeated, } = self
  {
    name,
    position,
    description,
    required,
    optional,
    repeated,
    example: Some(example),
  }
}

///|
impl Vocab for Declaration with fn signature(self) {
  match self {
    Bpm =>
      signature(
        "tempo in beats per minute, 4 beats per cycle; 120 without it",
        example="bpm(96); s(\"bd*4\")",
        required=[argument("tempo", Number)],
      )
    Delay =>
      signature(
        "times of the shared echo in beats, left and right, and how much repeats and is damped (0 to 0.95); without it, 0.75, 1, 0.42 and 0.35; right is as left when only left is given",
        example="delay(0.5, 0.75, 0.6); s(\"cp ~\").delay(0.5)",
        required=[argument("left_beats", Number)],
        optional=[
          argument("right_beats", Number),
          argument("feedback", Number),
          argument("damping", Number),
        ],
      )
    Master =>
      signature(
        "the whole mix: saturation (distortion) and glue compressor, from 0 to 1; off without it",
        example="master(0.3, 0.4); s(\"bd*4\") + s(\"hh*8\")",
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
        "a piece that ends: its sections, then the parts that play them in order (arrangement)",
        example="song(section(\"intro\", 2, s(\"hh*8\")), section(\"drop\", 4, s(\"bd*4\") + s(\"hh*8\")), part(\"a\", \"intro\"), part(\"b\", \"drop\"))",
        required=[argument("item", SongItem)],
        repeated=argument("item", SongItem),
      )
  }
}

///|
impl Vocab for PatternCall with fn signature(self) {
  match self {
    Literal(Sound) =>
      signature(
        "play drums, instruments and samples by name, each at its own pitch",
        example="s(\"bd hh sd hh\")",
        required=[argument("sounds", Sounds)],
      )
    Literal(Note) =>
      signature(
        "play pitches (melody, bass line): note names or MIDI numbers",
        example="note(\"c4 eb4 g4 60\")",
        required=[argument("notes", Text)],
      )
    Literal(Chord) =>
      signature(
        "play chords by name (harmony)",
        example="chord(\"Cm7 F7 Bbmaj7\")",
        required=[argument("chords", Text)],
      )
    Silence => signature("play nothing (rest, pause)", example="silence()")
    Stack =>
      signature(
        "play patterns together, as a + b does (layers)",
        example="stack(s(\"bd*4\"), s(\"hh*8\"))",
        required=[argument("pattern", Pattern)],
        repeated=argument("pattern", Pattern),
      )
    Cat =>
      signature(
        "play patterns in turn, one cycle each, or as many as the number before one says (fill, phrase, arrangement)",
        example="cat(3, note(\"<c4 d4>\"), note(\"g4*4\"))",
        required=[argument("pattern", Pattern)],
        repeated=argument("pattern", Pattern),
      )
  }
}

///|
impl Vocab for SongItem with fn signature(self) {
  match self {
    Bpm =>
      signature(
        "tempo of the song in beats per minute",
        example="song(bpm(96), section(\"a\", 1, s(\"bd*4\")), part(\"p\", \"a\"))",
        required=[argument("tempo", Number)],
      )
    Section =>
      signature(
        "name a pattern and say how many cycles it lasts (intro, verse, chorus, drop)",
        example="song(section(\"intro\", 2, s(\"hh*8\")), part(\"a\", \"intro\"))",
        required=[
          argument("name", Text),
          argument("length", Number),
          argument("pattern", Pattern),
        ],
      )
    Part =>
      signature(
        "play a section after the parts before it, or from a start in cycles",
        example="song(section(\"a\", 1, s(\"bd*4\")), part(\"p\", \"a\"), part(\"q\", \"a\", 2))",
        required=[argument("name", Text), argument("section", Text)],
        optional=[argument("start", Number)],
      )
    PartId =>
      signature(
        "a part with an id that stays when its name changes",
        example="song(section(\"a\", 1, s(\"bd*4\")), part_id(\"p1\", \"first\", \"a\"))",
        required=[
          argument("id", Text),
          argument("name", Text),
          argument("section", Text),
        ],
        optional=[argument("start", Number)],
      )
    Fill =>
      signature(
        "play a section wherever no part plays (gaps, breaks)",
        example="song(section(\"a\", 1, s(\"bd*4\")), part(\"p\", \"a\"), part(\"q\", \"a\", 2), fill(\"gap\", \"a\"))",
        required=[argument("prefix", Text), argument("section", Text)],
      )
  }
}

///|
impl Vocab for ArrangementMethod with fn signature(self) {
  match self {
    Repeat =>
      signature(
        "start the song again when it ends (loop)",
        example="song(section(\"a\", 1, s(\"bd*4\")), part(\"p\", \"a\")).repeat()",
      )
  }
}

///|
impl Vocab for TransformMethod with fn signature(self) {
  // What the method does to a control, with the values that the control takes.
  let within = (description : String) => {
    guard self.controls() is [key] && key.domain_text() is Some(domain) else {
      return description
    }
    "\{description}, \{domain}"
  }
  let control = (description : String, example : String) => {
    signature(within(description), example~, required=[
      argument("value", Control),
    ])
  }
  let filter = (description : String, example : String) => {
    signature(description, example~, required=[argument("cutoff", Control)], optional=[
      argument("resonance", Control),
    ])
  }
  match self {
    Fast =>
      signature(
        "play it this many times as fast (faster, speed up, double)",
        example="s(\"bd sd\").fast(2)",
        required=[argument("factor", Number)],
      )
    Slow =>
      signature(
        "stretch it over this many cycles (slower, slow down, half)",
        example="note(\"c3 eb3 g3 bb3\").slow(2)",
        required=[argument("factor", Number)],
      )
    Late =>
      signature(
        "move it later by part of a cycle (shift, nudge, swing)",
        example="s(\"hh*4\") + s(\"sd\").late(1/8)",
        required=[argument("offset", Number)],
      )
    Early =>
      signature(
        "move it earlier by part of a cycle (shift, nudge, rush)",
        example="s(\"hh*4\") + s(\"sd\").early(1/8)",
        required=[argument("offset", Number)],
      )
    FadeIn =>
      signature(
        "fade in: rise from silence over this many cycles",
        example="s(\"hh*8\").fadeIn(4)",
        required=[argument("cycles", Number)],
      )
    FadeOut =>
      signature(
        "fade out: fall to silence over this many cycles and stay there",
        example="s(\"hh*8\").fadeOut(4)",
        required=[argument("cycles", Number)],
      )
    Gate =>
      signature(
        within(
          "how much of its step each note lasts (length, short, staccato, legato)",
        ),
        example="note(\"c3 eb3 g3 bb3\").gate(0.3)",
        required=[argument("fraction", Number)],
      )
    Rev =>
      signature(
        "reverse the order of each cycle (backwards); .speed(-1) reverses a sample itself",
        example="note(\"c4 eb4 g4 bb4\").rev()",
      )
    Iter =>
      signature(
        "rotate: each cycle starts 1/n further on than the last",
        example="note(\"c4 eb4 g4 bb4\").iter(4)",
        required=[argument("n", Number)],
      )
    LoopCycle =>
      signature(
        "repeat one cycle, or several in a row, for ever; the first cycle is 0 (freeze)",
        example="s(\"hh*8?\").loopCycle(2)",
        required=[argument("start", Number)],
        optional=[argument("cycles", Number)],
      )
    Scramble =>
      signature(
        "shuffle: replace each of n slices of the cycle by a random one, with probability p (1 without it)",
        example="note(\"c4 eb4 g4 bb4\").scramble(4, 0.5)",
        required=[argument("n", Number)],
        optional=[argument("p", Number), argument("seed", Number)],
      )
    Ply =>
      signature(
        "repeat each note n times within its step (roll, ratchet, stutter)",
        example="s(\"bd ~ sd hh\").ply(2)",
        required=[argument("n", Number)],
      )
    Transpose =>
      signature(
        "move the pitch by whole semitones, down if negative; an octave is 12",
        example="note(\"c4 eb4 g4\").transpose(-12)",
        required=[argument("n", Number)],
      )
    DegradeBy =>
      signature(
        "drop notes at random, with probability p from 0 to 1 (thin out, sometimes)",
        example="s(\"hh*16\").degradeBy(0.4)",
        required=[argument("p", Number)],
      )
    Lpf =>
      filter(
        "low-pass filter: cut the highs above a cutoff frequency in Hz (darker, muffled); resonance, or Q, peaks there",
        "note(\"c2 g2\").s(\"sawtooth\").lpf(800, 4)",
      )
    Hpf =>
      filter(
        "high-pass filter: cut the lows below a cutoff frequency in Hz (thinner, brighter); resonance, or Q, peaks there",
        "s(\"bd hh sd hh\").hpf(400)",
      )
    Vib =>
      signature(
        "pitch vibrato: wobble each note by depth in semitones, optionally at rate in Hz (default 5.5 Hz)",
        example="note(\"c4 e4 g4\").s(\"flute\").vib(0.3, 5.5)",
        required=[argument("depth", Control)],
        optional=[argument("rate", Control)],
      )
    Attack =>
      control(
        "fade each note in over this many seconds (soft start, swell)", "note(\"c4 e4\").s(\"organ\").attack(0.2)",
      )
    Hold =>
      control(
        "keep each note at full level for this many seconds after its attack", "note(\"c4 e4\").hold(0.1)",
      )
    Decay =>
      control(
        "let each note fall over this many seconds after its attack and hold (pluck)",
        "note(\"c4 e4\").s(\"organ\").decay(0.2)",
      )
    Sustain =>
      control(
        "the level each note falls to in its decay", "note(\"c4 e4\").s(\"organ\").decay(0.1).sustain(0.4)",
      )
    Release =>
      control(
        "fade each note out over this many seconds when it ends (tail)", "note(\"c4 e4\").release(0.5)",
      )
    Gain =>
      control(
        "volume (amp, level, velocity, louder, quieter, mute); 1 changes nothing",
        "s(\"bd*4\") + s(\"hh*8\").gain(0.4)",
      )
    Pan =>
      control(
        "stereo position (panning): less than 0 is left, 0 the center, more is right",
        "s(\"hh*8\").pan(sine.range(-1, 1))",
      )
    Room =>
      control(
        "reverb: how much goes to the shared room (space, hall, wet)", "s(\"bd*4\") + s(\"~ sd\").room(0.5)",
      )
    Delay =>
      control(
        "echo: how much goes to the shared delay (repeats, dub)", "s(\"bd*4\") + s(\"~ cp\").delay(0.5)",
      )
    Duck =>
      control(
        "sidechain: how far each kick (bd) turns it down (pumping, ducking)", "s(\"bd*4\") + note(\"c2\").s(\"bass\").duck(0.8)",
      )
    Param =>
      signature(
        "set an input of an instrument by its name",
        example="sound reed(pitch, open = 900) { output 0.3 * saw(pitch).lpf(open); } s(\"reed\").param(\"open\", 400)",
        required=[argument("name", Text), argument("value", Control)],
      )
    Begin =>
      control(
        "start a sample at this part of its length (cut, trim, skip)", "s(\"piano_c4\").begin(0.02)",
      )
    End =>
      control(
        "stop a sample at this part of its length (cut, trim, shorten)", "s(\"kalimba_g5*4\").end(0.1)",
      )
    Speed =>
      control(
        "play a sample this many times as fast, and so higher; negative plays it backwards (reverse, rate)",
        "s(\"kalimba_g5*4\").speed(-1).end(0.1)",
      )
    Slice =>
      signature(
        "cut a sample into n equal pieces and play them by number, from 0 (chop)",
        example="s(\"piano_c2\").slice(8, \"0 1 0 2\")",
        required=[argument("n", Number), argument("indices", Text)],
      )
    Struct =>
      signature(
        "retrigger a pattern on the hits of a rhythm (gate, mask, rhythm)",
        example="chord(\"C Am\").struct(\"t ~ t t\")",
        required=[argument("rhythm", Text)],
      )
    LoopAt =>
      signature(
        "fit a sample to this many cycles (stretch, break, tempo)",
        example="s(\"piano_c2\").loopAt(4)",
        required=[argument("cycles", Number)],
      )
    Every =>
      signature(
        "do f in the first of every n cycles (variation, sometimes, occasionally)",
        example="s(\"bd hh sd hh\").every(4, fast(2).gain(0.5))",
        required=[argument("n", Number), argument("f", Callback)],
      )
    Jux =>
      signature(
        "do f on the right side only (stereo, wide)",
        example="note(\"c4 eb4 g4 bb4\").jux(rev())",
        required=[argument("f", Callback)],
      )
    Off =>
      signature(
        "add a copy, later by part of a cycle, with f done to it (echo, canon, harmony)",
        example="note(\"c4 eb4 g4\").off(1/8, transpose(12).gain(0.4))",
        required=[argument("offset", Number), argument("f", Callback)],
      )
    Superimpose =>
      signature(
        "add a copy on top, with f done to it (layer, double, harmony)",
        example="note(\"c3 eb3 g3\").superimpose(transpose(7).gain(0.4))",
        required=[argument("f", Callback)],
      )
  }
}

///|
fn ChordMethod::signature(self : ChordMethod) -> Signature {
  match self {
    Range =>
      signature(
        "after chord(...): keep its notes between two pitches, as in \"C3 C5\" (register)",
        example="chord(\"Cm7 F7\").range(\"C3 C5\")",
        required=[argument("bounds", Text)],
      )
    Spacing =>
      signature(
        "after chord(...): \"close\" keeps its notes together, \"drop2\" opens them (voicing, tight, spread, wide)",
        example="chord(\"Cm7 F7\").spacing(\"drop2\")",
        required=[argument("spacing", Text)],
      )
    Top =>
      signature(
        "after chord(...): its highest note, a pitch, or a note name for any octave (melody)",
        example="chord(\"Cm7 F7\").top(\"Eb\")",
        required=[argument("pitch", Text)],
      )
    Bass =>
      signature(
        "after chord(...): its lowest note, \"root\" or a note name without an octave (inversion)",
        example="chord(\"Cm7 F7\").bass(\"root\")",
        required=[argument("bass", Text)],
      )
    Rootless =>
      signature(
        "after chord(...): omit the chord root from upper voicings when 4+ tones are present (jazz, spread, bass)",
        example="chord(\"Cm9 Bmaj9\").rootless().voiceLead()",
      )
    VoiceLead =>
      signature(
        "after chord(...): move its notes as little as possible, \"nearest\", or keep shared ones, \"common\" (smooth)",
        example="chord(\"Cm7 F7 Bbmaj7\").voiceLead()",
        optional=[argument("mode", Text)],
      )
    Arp =>
      signature(
        "after chord(...): arpeggiate resolved chord voicings in order or by 0-based index pattern (arpeggio, broken)",
        example="chord(\"Cm9 Bmaj9\").voiceLead().arp(\"0 1 2 3\")",
        optional=[argument("indices", Text)],
      )
    Bassline =>
      signature(
        "after chord(...): project a smooth root or slash bassline from the progression (bass, root)",
        example="chord(\"C C/B Am Am/G\").bassline(\"E1 G2\")",
        optional=[argument("bounds", Text)],
      )
  }
}

///|
impl Vocab for Method with fn signature(self) {
  match self {
    Transform(transform) => transform.signature()
    Chord(chord) => chord.signature()
    Instrument =>
      signature(
        "choose what plays the notes before it (instrument, sound, sample)",
        example="note(\"c4 e4\").s(\"epiano\")",
        required=[argument("sounds", Sounds)],
      )
  }
}

///|
impl Vocab for SignalMethod with fn signature(self) {
  match self {
    Range =>
      signature(
        "move between these two values in place of 0 and 1 (depth, scale)",
        example="s(\"hh*8\").pan(sine.range(-1, 1))",
        required=[argument("from", Number), argument("to", Number)],
      )
    Fast =>
      signature(
        "move this many times as fast (faster)",
        example="s(\"hh*8\").gain(saw.fast(2))",
        required=[argument("factor", Number)],
      )
    Slow =>
      signature(
        "take this many cycles (slower)",
        example="s(\"hh*8\").gain(sine.slow(4))",
        required=[argument("factor", Number)],
      )
  }
}

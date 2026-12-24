// The names a score writes, one closed enum per position (ADR-0023). Each
// `all()` is the only expression that constructs its enum's cases, so a case
// missing from it fails `moon check --deny-warn` as an unused constructor;
// `parse_vocab` reads a name only through `all()`.

///|
priv trait Vocab {
  fn all() -> Array[Self]
  fn spec(Self) -> (String, Signature)
  fn name(Self) -> String = _
  fn signature(Self) -> Signature = _
}

///|
impl Vocab with fn name(self) {
  self.spec().0
}

///|
impl Vocab with fn signature(self) {
  self.spec().1
}

///|
fn[T : Vocab] parse_vocab(name : String) -> T? {
  T::all().iter().find_first(item => item.name() == name)
}

///|
fn[T : Vocab] vocab_calls(items : Array[T], position : Position) -> Array[Call] {
  [
    for item in items => {
      let (name, sig) = item.spec()
      sig.call(name, position)
    }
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
impl Vocab for Declaration with fn all() {
  [Bpm, Delay, Master]
}

///|
impl Vocab for Declaration with fn spec(self) {
  match self {
    Bpm =>
      (
        "bpm",
        sig("beats per minute, 4 beats per cycle; default 120", req=[
          arg("tempo", Number),
        ]),
      )
    Delay =>
      (
        "delay",
        sig(
          "shared stereo delay in beats (default 0.75, 1, 0.42, 0.35)",
          req=[arg("left_beats", Number)],
          opt=[
            arg("right_beats", Number),
            arg("feedback", Number),
            arg("damping", Number),
          ],
        ),
      )
    Master =>
      (
        "master",
        sig(
          "master bus soft-clipper drive and bus compressor glue (0..1; default off)",
          req=[arg("drive", Number)],
          opt=[arg("compression", Number)],
        ),
      )
  }
}

///|
extend Declaration with Vocab::{all}

///|
fn Declaration::parse(name : String) -> Declaration? {
  parse_vocab(name)
}

///|
/// A score's body that arranges sections, in place of a pattern.
priv enum Arrangement {
  Song
}

///|
impl Vocab for Arrangement with fn all() {
  [Song]
}

///|
impl Vocab for Arrangement with fn spec(self) {
  match self {
    Song =>
      (
        "song",
        sig(
          "finite arrangement",
          req=[arg("item", SongItem)],
          rep=arg("item", SongItem),
        ),
      )
  }
}

///|
extend Arrangement with Vocab::{all}

///|
fn Arrangement::parse(name : String) -> Arrangement? {
  parse_vocab(name)
}

///|
/// A call that writes a pattern: a quoted literal, silence, or a stack.
priv enum PatternCall {
  Literal(MiniLiteral)
  Silence
  Stack
}

///|
impl Vocab for PatternCall with fn all() {
  [Literal(Sound), Literal(Note), Literal(Chord), Silence, Stack]
}

///|
impl Vocab for PatternCall with fn spec(self) {
  match self {
    Literal(Sound) =>
      ("s", sig("drum or sample sounds", req=[arg("drums", Drums)]))
    Literal(Note) =>
      ("note", sig("MIDI numbers or note names", req=[arg("notes", Text)]))
    Literal(Chord) => ("chord", sig("chord names", req=[arg("chords", Text)]))
    Silence => ("silence", sig("silent pattern"))
    Stack =>
      (
        "stack",
        sig(
          "combine layers",
          req=[arg("pattern", Pattern)],
          rep=arg("pattern", Pattern),
        ),
      )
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
fn PatternCall::parse(name : String) -> PatternCall? {
  parse_vocab(name)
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
impl Vocab for SongItem with fn all() {
  [Bpm, Section, Part, PartId, Fill]
}

///|
impl Vocab for SongItem with fn spec(self) {
  match self {
    Bpm =>
      ("bpm", sig("the song's beats per minute", req=[arg("tempo", Number)]))
    Section =>
      (
        "section",
        sig("a named pattern that plays for a length in cycles", req=[
          arg("name", Text),
          arg("length", Number),
          arg("pattern", Pattern),
        ]),
      )
    Part =>
      (
        "part",
        sig(
          "play a section, after the previous part or from a start",
          req=[arg("name", Text), arg("section", Text)],
          opt=[arg("start", Number)],
        ),
      )
    PartId =>
      (
        "part_id",
        sig(
          "a part with a stable occurrence id",
          req=[arg("id", Text), arg("name", Text), arg("section", Text)],
          opt=[arg("start", Number)],
        ),
      )
    Fill =>
      (
        "fill",
        sig("play a section in the gaps between parts", req=[
          arg("prefix", Text),
          arg("section", Text),
        ]),
      )
  }
}

///|
extend SongItem with Vocab::{all, name}

///|
fn SongItem::parse(name : String) -> SongItem? {
  parse_vocab(name)
}

///|
/// A method after `song(…)`.
priv enum ArrangementMethod {
  Repeat
}

///|
impl Vocab for ArrangementMethod with fn all() {
  [Repeat]
}

///|
impl Vocab for ArrangementMethod with fn spec(self) {
  match self {
    Repeat => ("repeat", sig("repeat an arranged song"))
  }
}

///|
extend ArrangementMethod with Vocab::{all, name, signature}

///|
fn ArrangementMethod::parse(name : String) -> ArrangementMethod? {
  parse_vocab(name)
}

///|
fn ArrangementMethod::call(self : ArrangementMethod) -> Call {
  self.signature().call(self.name(), AfterSong)
}

///|
/// A pattern-to-pattern transform method, valid both after a pattern and as a
/// transform callback inside `every(n, …)` or `jux(…)`.
priv enum TransformMethod {
  Fast
  Slow
  FadeIn
  FadeOut
  Gate
  Rev
  Iter
  LoopCycle
  Ply
  Transpose
  DegradeBy
  Lpf
  Hpf
  Attack
  Hold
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
}

///|
impl Vocab for TransformMethod with fn all() {
  [
    Fast,
    Slow,
    FadeIn,
    FadeOut,
    Gate,
    Rev,
    Iter,
    LoopCycle,
    Ply,
    Transpose,
    DegradeBy,
    Lpf,
    Hpf,
    Attack,
    Hold,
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
  ]
}

///|
impl Vocab for TransformMethod with fn spec(self) {
  let num = (d, p) => sig(d, req=[arg(p, Number)])
  let ctrl = d => sig(d, req=[arg("value", Control)])
  let flt = d => {
    sig(d, req=[arg("cutoff", Control)], opt=[arg("resonance", Control)])
  }
  match self {
    Fast => ("fast", num("n× faster", "factor"))
    Slow => ("slow", num("n× slower", "factor"))
    FadeIn => ("fadeIn", num("fade up from silence over n cycles", "cycles"))
    FadeOut =>
      (
        "fadeOut",
        num("fade to silence over n cycles, then stay silent", "cycles"),
      )
    Gate => ("gate", num("audible fraction of each step (0–1)", "fraction"))
    Rev => ("rev", sig("reverse"))
    Iter => ("iter", num("rotate pattern left by 1/n cycle each cycle", "n"))
    LoopCycle =>
      (
        "loopCycle",
        sig(
          "loop one cycle, or several in a row, starting at cycle start; the first cycle is 0",
          req=[arg("start", Number)],
          opt=[arg("cycles", Number)],
        ),
      )
    Ply =>
      ("ply", num("repeat each event n times inside its original span", "n"))
    Transpose => ("transpose", num("shift pitches by n integer semitones", "n"))
    DegradeBy => ("degradeBy", num("drop with probability p (0–1)", "p"))
    Lpf => ("lpf", flt("low-pass cutoff and optional resonance (Q)"))
    Hpf => ("hpf", flt("high-pass cutoff and optional resonance (Q)"))
    Attack => ("attack", ctrl("note fade-in, seconds"))
    Hold => ("hold", ctrl("hold after attack, seconds"))
    Release => ("release", ctrl("note fade-out, seconds"))
    Gain => ("gain", ctrl("voice level"))
    Pan => ("pan", ctrl("stereo position (0 left, 1 right)"))
    Room => ("room", ctrl("send to shared room (0–1)"))
    Delay => ("delay", ctrl("send to shared stereo delay (0–1)"))
    Duck => ("duck", ctrl("sidechain ducking depth triggered by kick (0–1)"))
    Param =>
      (
        "param",
        sig("set a named instrument control", req=[
          arg("name", Text),
          arg("value", Control),
        ]),
      )
    Begin => ("begin", ctrl("where a sample starts (0–1), fixed at onset"))
    End => ("end", ctrl("where a sample stops (0–1), fixed at onset"))
    Speed => ("speed", ctrl("sample playback rate; negative plays backwards"))
    Slice =>
      (
        "slice",
        sig("slice a sample into n equal parts and sequence them", req=[
          arg("n", Number),
          arg("pattern", Text),
        ]),
      )
    LoopAt =>
      ("loopAt", num("fit a sample to n cycles and slow by n", "cycles"))
    Every =>
      (
        "every",
        sig("apply f every nth cycle", req=[
          arg("n", Number),
          arg("f", Callback),
        ]),
      )
    Jux =>
      ("jux", sig("split stereo, apply f to right", req=[arg("f", Callback)]))
  }
}

///|
extend TransformMethod with Vocab::{all, spec}

///|
fn TransformMethod::parse(name : String) -> TransformMethod? {
  parse_vocab(name)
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
impl Vocab for ChordMethod with fn all() {
  [Range, Spacing, Top, Bass, VoiceLead]
}

///|
impl Vocab for ChordMethod with fn spec(self) {
  let txt = (d, p) => sig(d, req=[arg(p, Text)])
  match self {
    Range =>
      (
        "range",
        txt(
          "constrain chord voicings to a pitch range (e.g. \"C3 D5\")", "bounds",
        ),
      )
    Spacing =>
      (
        "spacing",
        txt("choose chord spacing (\"close\" or \"drop2\")", "spacing"),
      )
    Top =>
      (
        "top",
        txt("constrain the highest chord tone (e.g. \"D4\" or \"D\")", "pitch"),
      )
    Bass =>
      (
        "bass",
        txt("constrain the lowest chord tone (\"root\" or pitch class)", "bass"),
      )
    VoiceLead =>
      (
        "voiceLead",
        sig(
          "voice-lead consecutive chords (\"nearest\" or \"common\"; default \"nearest\")",
          opt=[arg("mode", Text)],
        ),
      )
  }
}

///|
extend ChordMethod with Vocab::{all, name, spec}

///|
/// A method after a pattern: a pattern transform, a chord voicing method, or `.s("…")`.
priv enum Method {
  Transform(TransformMethod)
  Chord(ChordMethod)
  /// `.s("…")`, which chooses the instrument of notes.
  Instrument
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
impl Vocab for Method with fn spec(self) {
  match self {
    Transform(transform) => transform.spec()
    Chord(chord) => chord.spec()
    Instrument =>
      (
        "s",
        sig("play notes on an instrument or sample", req=[
          arg("instruments", Instruments),
        ]),
      )
  }
}

///|
extend Method with Vocab::{all, name, signature}

///|
fn Method::parse(name : String) -> Method? {
  parse_vocab(name)
}

///|
fn Method::call(self : Method) -> Call {
  self.signature().call(self.name(), AfterPattern)
}

///|
/// A method after a signal.
priv enum SignalMethod {
  Range
  Fast
  Slow
}

///|
impl Vocab for SignalMethod with fn all() {
  [Range, Fast, Slow]
}

///|
impl Vocab for SignalMethod with fn spec(self) {
  match self {
    Range =>
      (
        "range",
        sig("map 0→from, 1→to", req=[arg("from", Number), arg("to", Number)]),
      )
    Fast => ("fast", sig("n× faster", req=[arg("factor", Number)]))
    Slow => ("slow", sig("n× slower", req=[arg("factor", Number)]))
  }
}

///|
extend SignalMethod with Vocab::{all, name}

///|
fn SignalMethod::parse(name : String) -> SignalMethod? {
  parse_vocab(name)
}

///|
/// One insertion, deletion, substitution, or adjacent transposition in an identifier.
fn one_typo_apart(a : String, b : String) -> Bool {
  if a.length() > b.length() {
    return one_typo_apart(b, a)
  }
  guard b.length() - a.length() <= 1 else { return false }
  let mut i = 0
  while i < a.length() && a[i] == b[i] {
    i += 1
  }
  if a.length() < b.length() {
    return a[i:] == b[i + 1:]
  }
  guard i < a.length() else { return false }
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
  match [ for c in candidates if one_typo_apart(name, c) => c ] {
    [only] => Some("did you mean '.\{only}'?")
    _ => None
  }
}

///|
/// Whether a `let` binding may not take `name`: `let` and every call that can
/// stand where a binding's name is read.
fn is_reserved_name(name : String) -> Bool {
  name == "let" ||
  Declaration::parse(name) is Some(_) ||
  Arrangement::parse(name) is Some(_) ||
  PatternCall::parse(name) is Some(_)
}

///|
/// `items` as an English list: `a, b, or c`.
fn or_list(items : Array[String]) -> String {
  match items[:] {
    [] => ""
    [a] => a
    [a, b] => "\{a} or \{b}"
    [.. head, last] => head.join(", ") + ", or " + last
  }
}

///|
/// The call at the cursor in the position whose calls `parse` names: an
/// identifier naming one, directly followed by `(`. Consumes the name and
/// the `(` only when it returns a call.
fn[C] Parser::read_call(self : Parser, parse : (String) -> C?) -> C? {
  let start = self.pos
  let name = self.read_ident()
  if parse(name) is Some(call) && !self.at_end() && self.input[self.pos] == '(' {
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
  Json(
    match self {
      Declaration => "declaration"
      Arrangement => "arrangement"
      Pattern => "pattern"
      SongItem => "song-item"
      AfterSong => "after-song"
      AfterPattern => "after-pattern"
      Callback => "callback"
      AfterSignal => "after-signal"
    },
  )
}

///|
/// What completion offers in an argument. `Number` and `Text` offer nothing:
/// a number or length, and a quoted name or notation.
pub enum ArgumentKind {
  Drums
  Instruments
  Callback
  Control
  Pattern
  SongItem
  Number
  Text
}

///|
pub impl ToJson for ArgumentKind with fn to_json(self) {
  Json(
    match self {
      Drums => "drums"
      Instruments => "instruments"
      Callback => "callback"
      Control => "control"
      Pattern => "pattern"
      SongItem => "song-item"
      Number => "number"
      Text => "text"
    },
  )
}

///|
#derive(ToJson)
pub struct Argument {
  name : String
  kind : ArgumentKind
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
    "repeated": self.repeated.map(ToJson::to_json).unwrap_or(Json::null()),
  }
}

///|
/// A name written on its own.
#derive(ToJson)
pub struct Term {
  name : String
  description : String
}

///|
/// Default note pitch and gate fraction for auditioning an instrument.
#derive(ToJson)
pub struct InstrumentPreview {
  pitch : String
  gate : Double
}

///|
/// An instrument name, description, and default audition parameters.
#derive(ToJson)
pub struct InstrumentTerm {
  name : String
  description : String
  preview : InstrumentPreview
}

///|
let standard_instrument_previews : ReadOnlyArray[InstrumentPreview] = [
  { pitch: "C4", gate: 0.45, }, // triangle
  { pitch: "C2", gate: 0.45, }, // bass
  { pitch: "C4", gate: 0.55, }, // pad
  { pitch: "C4", gate: 0.45, }, // pluck
  { pitch: "C4", gate: 0.45, }, // sawtooth
]

///|
let host_instrument_preview : InstrumentPreview = { pitch: "C4", gate: 0.45, }

///|
fn instrument_preview(instrument : @sound.Instrument) -> InstrumentPreview {
  standard_instrument_previews
  .get(instrument.number())
  .unwrap_or(host_instrument_preview)
}

///|
/// The instruments; `default` is what a note plays without `.s`.
#derive(ToJson)
pub struct Instruments {
  default : InstrumentTerm
  others : Array[InstrumentTerm]
}

///|
/// A sample name and its waveform source.
pub struct SampleTerm {
  name : String
  description : String
  source : @sound.SampleSource
}

///|
pub impl ToJson for SampleTerm with fn to_json(self) {
  {
    "name": Json(self.name),
    "description": Json(self.description),
    "source": Json(self.source.name()),
  }
}

///|
/// Every name a score writes outside the notation in strings (ADR-0023).
#derive(ToJson)
pub struct Vocabulary {
  drums : Array[Term]
  instruments : Instruments
  /// Built-in and project samples accepted by both `s("…")` and `.s("…")`.
  samples : Array[SampleTerm]
  signals : Array[Term]
  calls : Array[Call]
}

///|
pub fn vocabulary(
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> Vocabulary {
  let default = @sound.Instrument::default()
  let inst = (i : @sound.Instrument) => {
    name: i.name(),
    description: i.description().unwrap_or("host instrument"),
    preview: instrument_preview(i),
  }
  {
    drums: [
      for d in @sound.Drum::all() => {
        { name: d.name(), description: d.description(), }
      }
    ],
    instruments: {
      default: inst(default),
      others: [
        for other in catalog.instruments() if other != default => inst(other)
      ],
    },
    samples: [
      for s in catalog.samples() => {
        {
          name: s.name(),
          description: s
          .description()
          .unwrap_or("local recording, MIDI \{s.root_pitch().midi()}"),
          source: s.source(),
        }
      }
    ],
    signals: [
      for shape in @score.SignalShape::all() => {
        { name: shape.name(), description: signal_shape_description(shape), }
      }
    ],
    calls: [
      ..vocab_calls(Declaration::all(), Declaration),
      ..vocab_calls(Arrangement::all(), Arrangement),
      ..vocab_calls(PatternCall::all(), Pattern),
      ..vocab_calls(SongItem::all(), SongItem),
      ..vocab_calls(ArrangementMethod::all(), AfterSong),
      ..vocab_calls(Method::all(), AfterPattern),
      ..vocab_calls(TransformMethod::all(), Callback),
      ..vocab_calls(SignalMethod::all(), AfterSignal),
    ],
  }
}

///|
fn arg(name : String, kind : ArgumentKind) -> Argument {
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
fn sig(
  description : String,
  req~ : Array[Argument] = [],
  opt~ : Array[Argument] = [],
  rep? : Argument,
) -> Signature {
  { description, required: req, optional: opt, repeated: rep, }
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

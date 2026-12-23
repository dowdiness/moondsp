// The names a score writes, one closed enum per position (ADR-0023). Each
// `all()` is the only expression that constructs its enum's cases, so a case
// missing from it fails `moon check --deny-warn` as an unused constructor;
// `parse` reads a name only through `all()`.

///|
fn[T] lookup_by_name(
  items : Array[T],
  name_of : (T) -> String,
  target : String,
) -> T? {
  items.iter().find_first(item => name_of(item) == target)
}

///|
/// A declaration before the score's body, ending in `;`.
priv enum Declaration {
  Bpm
  Delay
  Master
}

///|
fn Declaration::all() -> Array[Declaration] {
  [Bpm, Delay, Master]
}

///|
fn Declaration::name(self : Declaration) -> String {
  match self {
    Bpm => "bpm"
    Delay => "delay"
    Master => "master"
  }
}

///|
fn Declaration::parse(name : String) -> Declaration? {
  lookup_by_name(Declaration::all(), Declaration::name, name)
}

///|
/// A score's body that arranges sections, in place of a pattern.
priv enum Arrangement {
  Song
}

///|
fn Arrangement::all() -> Array[Arrangement] {
  [Song]
}

///|
fn Arrangement::name(self : Arrangement) -> String {
  match self {
    Song => "song"
  }
}

///|
fn Arrangement::parse(name : String) -> Arrangement? {
  lookup_by_name(Arrangement::all(), Arrangement::name, name)
}

///|
/// A call that writes a pattern: a quoted literal, silence, or a stack.
priv enum PatternCall {
  Literal(MiniLiteral)
  Silence
  Stack
}

///|
fn PatternCall::all() -> Array[PatternCall] {
  [Literal(Sound), Literal(Note), Literal(Chord), Silence, Stack]
}

///|
fn PatternCall::name(self : PatternCall) -> String {
  match self {
    Literal(Sound) => "s"
    Literal(Note) => "note"
    Literal(Chord) => "chord"
    Silence => "silence"
    Stack => "stack"
  }
}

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
  lookup_by_name(PatternCall::all(), PatternCall::name, name)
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
fn SongItem::all() -> Array[SongItem] {
  [Bpm, Section, Part, PartId, Fill]
}

///|
fn SongItem::name(self : SongItem) -> String {
  match self {
    Bpm => "bpm"
    Section => "section"
    Part => "part"
    PartId => "part_id"
    Fill => "fill"
  }
}

///|
fn SongItem::parse(name : String) -> SongItem? {
  SongItem::all().iter().find_first(item => item.name() == name)
}

///|
/// A method after `song(…)`.
priv enum ArrangementMethod {
  Repeat
}

///|
fn ArrangementMethod::all() -> Array[ArrangementMethod] {
  [Repeat]
}

///|
fn ArrangementMethod::name(self : ArrangementMethod) -> String {
  match self {
    Repeat => "repeat"
  }
}

///|
fn ArrangementMethod::parse(name : String) -> ArrangementMethod? {
  ArrangementMethod::all()
  .iter()
  .find_first(candidate => candidate.name() == name)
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
fn TransformMethod::all() -> Array[TransformMethod] {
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
fn TransformMethod::name(self : TransformMethod) -> String {
  match self {
    Fast => "fast"
    Slow => "slow"
    FadeIn => "fadeIn"
    FadeOut => "fadeOut"
    Gate => "gate"
    Rev => "rev"
    Iter => "iter"
    LoopCycle => "loopCycle"
    Ply => "ply"
    Transpose => "transpose"
    DegradeBy => "degradeBy"
    Lpf => "lpf"
    Hpf => "hpf"
    Attack => "attack"
    Hold => "hold"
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
  }
}

///|
fn TransformMethod::parse(name : String) -> TransformMethod? {
  TransformMethod::all()
  .iter()
  .find_first(candidate => candidate.name() == name)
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
  /// `.s("…")`, which chooses the instrument of notes.
  Instrument
}

///|
fn Method::all() -> Array[Method] {
  [
    ..TransformMethod::all().map(m => Method::Transform(m)),
    ..ChordMethod::all().map(m => Method::Chord(m)),
    Instrument,
  ]
}

///|
fn Method::name(self : Method) -> String {
  match self {
    Transform(transform) => transform.name()
    Chord(chord) => chord.name()
    Instrument => "s"
  }
}

///|
fn Method::parse(name : String) -> Method? {
  Method::all().iter().find_first(candidate => candidate.name() == name)
}

///|
/// A method after a signal.
priv enum SignalMethod {
  Range
  Fast
  Slow
}

///|
fn SignalMethod::all() -> Array[SignalMethod] {
  [Range, Fast, Slow]
}

///|
fn SignalMethod::name(self : SignalMethod) -> String {
  match self {
    Range => "range"
    Fast => "fast"
    Slow => "slow"
  }
}

///|
fn SignalMethod::parse(name : String) -> SignalMethod? {
  SignalMethod::all().iter().find_first(candidate => candidate.name() == name)
}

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
  Declaration::parse(name) is Some(_) ||
  Arrangement::parse(name) is Some(_) ||
  PatternCall::parse(name) is Some(_)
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
/// Default note pitch and gate fraction for auditioning an instrument.
pub struct InstrumentPreview {
  pitch : String
  gate : Double
}

///|
pub impl ToJson for InstrumentPreview with fn to_json(self) {
  { "pitch": Json(self.pitch), "gate": Json::number(self.gate) }
}

///|
/// An instrument name, description, and default audition parameters.
pub struct InstrumentTerm {
  name : String
  description : String
  preview : InstrumentPreview
}

///|
pub impl ToJson for InstrumentTerm with fn to_json(self) {
  {
    "name": Json(self.name),
    "description": Json(self.description),
    "preview": ToJson::to_json(self.preview),
  }
}

///|
/// The root pitch as `note("…")` writes it, to a thousandth of a semitone.
fn pitch_text(root : @pitch.RootPitch) -> String {
  let midi = root.midi()
  let number = midi.to_int()
  let thousandths = ((midi - number.to_double()) * 1000.0).round().to_int()
  if thousandths == 1000 {
    return (number + 1).to_string()
  }
  if thousandths != 0 {
    return "\{number}.\{thousandths.to_string().pad_start(3, '0')}"
  }
  let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
  "\{names[number % 12]}\{number / 12 - 1}"
}

///|
fn instrument_preview(instrument : @sound.Instrument) -> InstrumentPreview {
  let gate = if instrument.name() == "pad" { 0.55 } else { 0.45 }
  { pitch: pitch_text(instrument.root_pitch()), gate, }
}

///|
/// The instruments; `default` is what a note plays without `.s`.
pub struct Instruments {
  default : InstrumentTerm
  others : Array[InstrumentTerm]
}

///|
pub impl ToJson for Instruments with fn to_json(self) {
  {
    "default": ToJson::to_json(self.default),
    "others": ToJson::to_json(self.others),
  }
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
pub struct Vocabulary {
  /// The instruments that do not follow the pitch, except the default one.
  drums : Array[Term]
  /// The other instruments. `s("…")` and `.s("…")` accept every sound here.
  instruments : Instruments
  /// Built-in and project samples.
  samples : Array[SampleTerm]
  signals : Array[Term]
  calls : Array[Call]
}

///|
pub impl ToJson for Vocabulary with fn to_json(self) {
  {
    "drums": ToJson::to_json(self.drums),
    "instruments": ToJson::to_json(self.instruments),
    "samples": ToJson::to_json(self.samples),
    "signals": ToJson::to_json(self.signals),
    "calls": ToJson::to_json(self.calls),
  }
}

///|
pub fn vocabulary(
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> Vocabulary {
  let slot = @sound.Instrument::default().number()
  let default = catalog.instrument_at(slot).unwrap()
  let instrument = (instrument : @sound.Instrument) => {
    name: instrument.name(),
    description: instrument.description().unwrap_or("host instrument"),
    preview: instrument_preview(instrument),
  }
  {
    drums: catalog
    .instruments()
    .iter()
    .filter(other => !other.is_pitched() && other != default)
    .map(drum => Term::{
      name: drum.name(),
      description: drum.description().unwrap_or("host instrument"),
    })
    .collect(),
    instruments: {
      default: instrument(default),
      others: catalog
      .instruments()
      .iter()
      .filter(other => other.is_pitched() && other != default)
      .map(instrument)
      .collect(),
    },
    samples: catalog
    .samples()
    .map(sample => {
      name: sample.name(),
      description: sample
      .description()
      .unwrap_or("local recording, MIDI \{sample.root_pitch().midi()}"),
      source: sample.source(),
    }),
    signals: @score.SignalShape::all().map(shape => {
      name: shape.name(),
      description: signal_shape_description(shape),
    }),
    calls: [
      ..calls_for(
        Declaration::all(),
        Declaration,
        Declaration::name,
        Declaration::signature,
      ),
      ..calls_for(
        Arrangement::all(),
        Arrangement,
        Arrangement::name,
        Arrangement::signature,
      ),
      ..calls_for(
        PatternCall::all(),
        Pattern,
        PatternCall::name,
        PatternCall::signature,
      ),
      ..calls_for(
        SongItem::all(),
        SongItem,
        SongItem::name,
        SongItem::signature,
      ),
      ..calls_for(
        ArrangementMethod::all(),
        AfterSong,
        ArrangementMethod::name,
        ArrangementMethod::signature,
      ),
      ..calls_for(Method::all(), AfterPattern, Method::name, Method::signature),
      ..calls_for(
        TransformMethod::all(),
        Callback,
        TransformMethod::name,
        TransformMethod::signature,
      ),
      ..calls_for(
        SignalMethod::all(),
        AfterSignal,
        SignalMethod::name,
        SignalMethod::signature,
      ),
    ],
  }
}

///|
fn[T] calls_for(
  items : Array[T],
  position : Position,
  name_of : (T) -> String,
  signature_of : (T) -> Signature,
) -> Array[Call] {
  [
    for item in items => signature_of(item).call(name_of(item), position)
  ]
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
fn Declaration::signature(self : Declaration) -> Signature {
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
fn Arrangement::signature(self : Arrangement) -> Signature {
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
fn PatternCall::signature(self : PatternCall) -> Signature {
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
fn SongItem::signature(self : SongItem) -> Signature {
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
fn ArrangementMethod::call(self : ArrangementMethod) -> Call {
  self.signature().call(self.name(), AfterSong)
}

///|
fn ArrangementMethod::signature(self : ArrangementMethod) -> Signature {
  match self {
    Repeat => signature("repeat an arranged song")
  }
}

///|
fn Method::call(self : Method) -> Call {
  self.signature().call(self.name(), AfterPattern)
}

///|
fn TransformMethod::signature(self : TransformMethod) -> Signature {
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
fn Method::signature(self : Method) -> Signature {
  match self {
    Transform(transform) => transform.signature()
    Chord(chord) => chord.signature()
    Instrument =>
      signature("play notes on an instrument or sample", required=[
        argument("sounds", Sounds),
      ])
  }
}

///|
fn SignalMethod::signature(self : SignalMethod) -> Signature {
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

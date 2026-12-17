///|
/// A playable phrase. Its layers keep their own periods and changing controls.
struct Pattern(@pattern.PatternSnapshot[ScoreEvent, Unit])

///|
/// Use a lowered document as a phrase, preserving its controls.
pub fn Pattern::from_snapshot(
  snapshot : @pattern.PatternSnapshot[ScoreEvent, Unit],
) -> Pattern {
  Pattern(snapshot)
}

///|
/// Inspect individual layers and their control signals.
pub fn Pattern::snapshot(
  self : Pattern,
) -> @pattern.PatternSnapshot[ScoreEvent, Unit] {
  self.0
}

///|
let first_cycle : @pattern.TimeSpan = @pattern.TimeSpan(
  @time.Rational::from_int(0),
  @time.Rational::from_int(1),
)

///|
/// Read the first cycle, or a chosen span, with each control sampled
/// at the event's onset. The pattern and its changing signals stay intact.
pub fn Pattern::events(
  self : Pattern,
  during~ : @pattern.TimeSpan = first_cycle,
) -> Array[@pattern.Event[ScoreEvent]] raise @pattern.QueryError {
  self.0.pat().query(during)
}

///|
fn play(sound : @sound.Sound) -> Pattern {
  Pattern(
    @pattern.PatternSnapshot::atom(ScoreEvent(sound), content=sound.content()),
  )
}

///|
/// One note per cycle, pitched in MIDI note numbers.
pub fn note(
  pitch : Double,
  instrument~ : @sound.Instrument = @sound.Instrument::default(),
) -> Pattern {
  play(Note(instrument, pitch~))
}

///|
/// One drum hit per cycle.
pub fn hit(drum : @sound.Drum) -> Pattern {
  play(Hit(drum))
}

///|
pub(all) suberror UnknownSample {
  UnknownSample(String)
}

///|
pub impl Show for UnknownSample with fn output(self, logger) {
  let UnknownSample(name) = self
  logger.write_string("no sample named '\{name}' in the standard sound bank")
}

///|
/// A standard sound by name or a sample from the musician's own catalog.
trait SampleRef {
  fn resolve_sample(Self) -> @sound.Sample raise UnknownSample
}

///|
pub impl SampleRef for String with fn resolve_sample(self) {
  @sound.Catalog::standard()
  .resolve(self)
  .unwrap_or_else(() => raise UnknownSample(self))
}

///|
pub impl SampleRef for @sound.Sample with fn resolve_sample(self) {
  self
}

///|
/// Trigger a sample once per cycle, at its original pitch unless specified.
pub fn[S : SampleRef] sample(
  sound : S,
  pitch? : Double,
) -> Pattern raise UnknownSample {
  let sample = S::resolve_sample(sound)
  play(Play(sample, pitch=pitch.unwrap_or(sample.root_pitch().midi())))
}

///|
/// Reserve a silent slot in a sequence.
pub fn rest() -> Pattern {
  Pattern(@pattern.PatternSnapshot::silence())
}

///|
/// Give each part an equal share of each cycle.
pub fn sequence(parts : Array[Pattern]) -> Pattern {
  Pattern(@pattern.PatternSnapshot::sequence(parts.map(p => p.0)))
}

///|
/// Play all parts together, in order. Equivalent to combining them with +.
pub fn stack(parts : Array[Pattern]) -> Pattern {
  Pattern(@pattern.PatternSnapshot::stack(parts.map(p => p.0)))
}

///|
pub impl Add for Pattern with fn add(self, other) {
  stack([self, other])
}

///|
/// Reverse each cycle.
pub fn Pattern::rev(self : Pattern) -> Pattern {
  Pattern(self.0.retime(Reverse))
}

///|
/// An integer or exact fraction of the original speed.
trait TimeFactor {
  fn scale(Self) -> @pattern.TimeScale raise @pattern.InvalidTimeScale
}

///|
pub impl TimeFactor for Int32 with fn scale(self) {
  @pattern.TimeScale(@time.Rational::from_int(self))
}

///|
pub impl TimeFactor for @time.Rational with fn scale(self) {
  @pattern.TimeScale(self)
}

///|
pub impl TimeFactor for @pattern.TimeScale with fn scale(self) {
  self
}

///|
/// Run the music and its control signals faster by a positive factor.
pub fn[F : TimeFactor] Pattern::fast(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  Pattern(self.0.retime(Fast(F::scale(factor))))
}

///|
/// Stretch the music and its control signals by a positive factor.
pub fn[F : TimeFactor] Pattern::slow(
  self : Pattern,
  factor : F,
) -> Pattern raise @pattern.InvalidTimeScale {
  Pattern(self.0.retime(Slow(F::scale(factor))))
}

///|
/// Multiply the level of every layer, keeping changes in dynamics.
pub fn Pattern::gain(
  self : Pattern,
  level : Double,
) -> Pattern raise @pattern.InvalidControl {
  Pattern(self.0.with_control(Gain, level))
}

///|
/// Pan from left (-1) through center (0) to right (1).
pub fn Pattern::pan(
  self : Pattern,
  position : Double,
) -> Pattern raise @pattern.InvalidControl {
  Pattern(self.0.with_control(Pan, position))
}

///|
/// Send a fraction of the sound to the shared room reverb (0 to 1).
pub fn Pattern::room(
  self : Pattern,
  amount : Double,
) -> Pattern raise @pattern.InvalidControl {
  Pattern(self.0.with_control(ReverbSend, amount))
}

///|
/// Send a fraction of the sound to the tempo-synced delay (0 to 1).
pub fn Pattern::delay(
  self : Pattern,
  amount : Double,
) -> Pattern raise @pattern.InvalidControl {
  Pattern(self.0.with_control(DelaySend, amount))
}

///|
/// Turn the music down on kick hits, by a fraction from 0 to 1.
pub fn Pattern::duck(
  self : Pattern,
  depth : Double,
) -> Pattern raise @pattern.InvalidControl {
  Pattern(self.0.with_control(Duck, depth))
}

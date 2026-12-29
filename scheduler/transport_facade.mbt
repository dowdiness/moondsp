///|
/// The fastest tempo the transport accepts.
const FASTEST_BPM : Double = 1000.0

///|
/// Why the scheduler cannot use this audio context.
#derive(Eq, Debug)
pub suberror SetupError {
  /// Not a whole number of hertz from 1 through 384000.
  UnsupportedSampleRate
  /// Not from 1 through 65536 frames.
  UnsupportedBlockSize
  /// The sound with this number makes no voices for this context.
  UnplayableSound(Int32, @moondsp.VoicePoolError)
}

///|
pub fn SetupError::message(self : SetupError) -> String {
  match self {
    UnsupportedSampleRate =>
      "the scheduler needs a whole sample rate from 1 to 384000 Hz"
    UnsupportedBlockSize => "the scheduler needs a block of 1 to 65536 frames"
    UnplayableSound(number, error) =>
      "sound \{number} makes no voices: \{error}"
  }
}

///|
pub impl Show for SetupError with fn output(self, logger) {
  logger.write_string(self.message())
}

///|
fn transport_format(
  ctx : @moondsp.DspContext,
) -> (@transport.SampleRate, @transport.BlockFrames) raise SetupError {
  let rate = @transport.SampleRate(ctx.sample_rate.hz) catch {
    _ => raise UnsupportedSampleRate
  }
  let frames = @transport.BlockFrames(ctx.block_size) catch {
    _ => raise UnsupportedBlockSize
  }
  (rate, frames)
}

///|
/// The longest span one block of `frames` at `sample_rate` can query: its span
/// at the fastest tempo, so no later tempo change exceeds it.
pub fn max_query_window_for(
  sample_rate~ : @transport.SampleRate,
  frames~ : @transport.BlockFrames,
) -> @pattern.QueryWindow {
  let fastest_tempo = @transport.Tempo(FASTEST_BPM) catch {
    _ => abort("the fastest tempo is in range")
  }
  let block_span = @transport.Clock::at_start(fastest_tempo, sample_rate).block_span(
    frames,
  )
  guard @pattern.QueryWindow::from_span(block_span) is Some(window) else {
    abort("a block of at least one frame spans positive musical time")
  }
  window
}

///|
/// The sample rate the scheduler's clock counts.
pub fn PatternScheduler::sample_rate(
  self : PatternScheduler,
) -> @transport.SampleRate {
  self.sample_rate
}

///|
pub fn PatternScheduler::sample_counter(self : PatternScheduler) -> Int64 {
  self.clock.sample()
}

///|
/// Current zero-based musical cycle position from the authoritative clock.
pub fn PatternScheduler::cycle_position(self : PatternScheduler) -> Double {
  self.clock.position().to_double()
}

///|
/// Current accepted tempo, rounded to the nearest 0.001 BPM.
pub fn PatternScheduler::bpm(self : PatternScheduler) -> Double {
  self.clock.tempo().bpm()
}

///|
pub fn PatternScheduler::tempo(self : PatternScheduler) -> @transport.Tempo {
  self.clock.tempo()
}

///|
fn PatternScheduler::retime(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> Unit {
  self.clock.set_tempo(tempo)
  for pool in self.compiled.pools {
    for row in pool.notes {
      if row.gated && !row.held {
        row.retime(self.clock)
      }
    }
  }
}

///|
/// Why music cannot play on this scheduler.
#derive(Eq, Debug)
pub(all) suberror FitError {
  InvalidTempo(Double)
  /// A pattern entry has no known period or exceeds `@pattern.MAX_PERIOD` cycles.
  InvalidLoopPeriod
  /// A repeating song's repetition is shorter than one audio block.
  RepeatShorterThanBlock
  /// An offline recording needs at least one sample per pass.
  RepeatShorterThanFrame
  /// A finite song's end lies beyond the transport's range.
  SongEndOutOfRange
  EvaluationLimit
}

///|
pub fn FitError::message(self : FitError) -> String {
  match self {
    InvalidTempo(bpm) => "unsupported tempo: \{bpm} BPM"
    InvalidLoopPeriod =>
      "each pattern entry needs a known period of at most \{@pattern.MAX_PERIOD} cycles"
    RepeatShorterThanBlock => "repeated song must span at least one audio block"
    RepeatShorterThanFrame =>
      "a repeated song needs at least one sample frame per pass"
    SongEndOutOfRange => "song end exceeds transport range"
    EvaluationLimit => "score exceeds the control evaluation budget"
  }
}

///|
pub impl Show for FitError with fn output(self, logger) {
  logger.write_string(self.message())
}

///|
pub fn PatternScheduler::set_tempo(
  self : PatternScheduler,
  tempo : @transport.Tempo,
) -> Unit raise FitError {
  if @read.current(self.compiled.run) is Some(program) {
    guard @read.fits_tempo(program, tempo) else { raise RepeatShorterThanBlock }
  }
  self.retime(tempo)
}

///|
pub suberror ReplaceError {
  /// A different arrangement requires a new run.
  ArrangementChanged
  /// What rings in the effects would be lost.
  HasEffects
  EvaluationLimit
}

///|
/// Only a compiled program admitted for this scheduler, format and tempo
/// can start or replace a performance. Ownership is part of the binding.
// `pub` keeps the layout visible to `#valtype` holders in other packages.
#valtype
#warnings("-pub_struct_all_private")
pub struct ExecutableScore {
  priv source : @session.BoundScore[PatternScheduler]
  priv tempo : @transport.Tempo
  priv stop : Int64
  priv places : Places
}

///|
struct EndPosition {
  mut sample : Int64
  mut cycle : Double
}

///|
pub fn EndPosition::EndPosition() -> EndPosition {
  { sample: 0L, cycle: 0.0, }
}

///|
pub fn EndPosition::sample(self : EndPosition) -> Int64 {
  self.sample
}

///|
pub fn EndPosition::cycle(self : EndPosition) -> Double {
  self.cycle
}

///|
pub fn ExecutableScore::capture_end(
  self : ExecutableScore,
  end : EndPosition,
) -> Bool {
  end.capture(
    @session.owner(self.source).clock,
    self.stop,
    @session.program(self.source),
  )
}

///|
fn EndPosition::capture(
  self : EndPosition,
  clock : @transport.Clock,
  stop : Int64,
  program : @read.Program,
) -> Bool {
  guard stop >= 0L && clock.tick() >= stop else { return false }
  self.sample = clock.sample_at_tick(stop)
  self.cycle = @read.end_cycle(program)
  true
}

///|
pub fn destination(
  _key : @port.Key,
  self : PatternScheduler,
) -> @port.Destination[PatternScheduler] {
  @port.Destination(@session.destination(self, self.compiled.session))
}

///|
pub fn at(
  input : @port.Candidate[PatternScheduler],
  tempo : @transport.Tempo,
  sounds~ : ReadOnlyArray[PoolSpec],
  places~ : Places,
) -> ExecutableScore raise FitError {
  let candidate = input.0
  let owner = @session.owner(candidate)
  let program = @session.program(candidate)
  guard @read.fits_tempo(program, tempo) else { raise RepeatShorterThanBlock }
  let stop = @read.stop_tick(program, owner.clock)
  guard stop != @read.END_OUT_OF_RANGE else { raise SongEndOutOfRange }
  if first_block_reads(program, sounds) > @read.READ_LIMIT.to_int64() {
    raise FitError::EvaluationLimit
  }
  { source: candidate, tempo, stop, places, }
}

///|
pub fn ExecutableScore::with_tempo(
  self : ExecutableScore,
  tempo : @transport.Tempo,
) -> ExecutableScore raise FitError {
  guard @read.fits_tempo(@session.program(self.source), tempo) else {
    raise RepeatShorterThanBlock
  }
  { ..self, tempo, }
}

///|
pub fn ExecutableScore::tempo(self : ExecutableScore) -> @transport.Tempo {
  self.tempo
}

///|
pub fn comparison(
  _key : @port.Key,
  next : ExecutableScore,
) -> @port.Pair raise ReplaceError {
  let m = next.source
  guard @read.current(@session.owner(m).compiled.run) is Some(base) else {
    raise ArrangementChanged
  }
  { base, next: @session.program(m), }
}

///|
fn ExecutableScore::rewind(self : ExecutableScore) -> PatternScheduler {
  let owner = @session.owner(self.source)
  owner.reset_transport()
  owner.clock.set_tempo(self.tempo)
  owner
}

///|
fn ExecutableScore::install(
  self : ExecutableScore,
  owner : PatternScheduler,
) -> Unit {
  owner.compiled.install(self.stop, @session.catalog(self.source))
  owner.mix.places = self.places
}

///|
pub fn start(score : ExecutableScore) -> Unit {
  let owner = score.rewind()
  @session.restart(score.source)
  score.install(owner)
}

///|
/// An admitted change, bound to both the playing score and its successor.
struct Replacement {
  score : ExecutableScore
  change : @port.Comparison
  sounds : PoolChange
}

///|
/// Check the layout and the cost of continuing with the current voices
/// before the host starts loading anything for the new score. `sounds` are those it was
/// compiled for.
pub fn replacement(
  score : ExecutableScore,
  change : @port.Comparison,
  sounds~ : PoolChange,
) -> Replacement raise ReplaceError {
  guard @read.compatible(change.0) else { raise ArrangementChanged }
  let owner = @session.owner(score.source)
  guard owner.mix.places.is_empty() && score.places.is_empty() else {
    raise HasEffects
  }
  if owner.compiled.required_block_reads(
      @session.program(score.source),
      sounds.pools,
      mode=LiveReplace,
    ) >
    @read.READ_LIMIT.to_int64() {
    raise EvaluationLimit
  }
  { score, change, sounds, }
}

///|
/// A host callback can start another score during loading. Commit only
/// while this change still applies to the current performance.
pub fn Replacement::commit(self : Replacement) -> Bool {
  let { score, change, sounds, } = self
  guard @session.replace(score.source, change.0) else { return false }
  let owner = @session.owner(score.source)
  sounds.commit()
  score.install(owner)
  owner.retime(score.tempo)
  true
}

///|
/// Silence the old performance before retiring any of its bindings.
pub fn PatternScheduler::reset_transport(self : PatternScheduler) -> Unit {
  self.mix.silence(self.compiled.pools)
  self.compiled.reset()
  self.clock.reset()
  self.rejected_notes = 0
}

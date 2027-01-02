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
) -> (@meter.SampleRate, @meter.BlockFrames) raise SetupError {
  let rate = @meter.SampleRate(ctx.sample_rate.hz) catch {
    _ => raise UnsupportedSampleRate
  }
  let frames = @meter.BlockFrames(ctx.block_size) catch {
    _ => raise UnsupportedBlockSize
  }
  (rate, frames)
}

///|
/// The longest span one block of `frames` at `sample_rate` can query: its span
/// at the fastest tempo, so no later tempo change exceeds it.
pub fn max_query_window_for(
  sample_rate~ : @meter.SampleRate,
  frames~ : @meter.BlockFrames,
) -> @pattern.QueryWindow {
  let fastest_tempo = @meter.Tempo(FASTEST_BPM) catch {
    _ => abort("the fastest tempo is in range")
  }
  let block_span = @meter.TickGrid(sample_rate).block_span(
    frames, fastest_tempo,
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
) -> @meter.SampleRate {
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
pub fn PatternScheduler::tempo(self : PatternScheduler) -> @meter.Tempo {
  self.clock.tempo()
}

///|
fn PatternScheduler::retime(
  self : PatternScheduler,
  tempo : @meter.Tempo,
) -> Unit {
  self.clock.set_tempo(tempo)
  for pool in self.compiled.pools {
    for row in pool.notes {
      if row.note.is_held {
        row.note.retime(self.clock)
      }
    }
  }
  self.mix.effects.retime(self.clock)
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
  tempo : @meter.Tempo,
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
  EvaluationLimit
}

///|
/// A score that its scheduler can play at `tempo`, with its sounds and effects. Only such
/// a score can start or replace a performance.
// `pub` keeps the layout visible to `#valtype` holders in other packages.
#valtype
#warnings("-pub_struct_all_private")
pub struct PlayableScore {
  priv source : @session.BoundScore[PatternScheduler]
  priv tempo : @meter.Tempo
  priv stop : Int64
  priv sounds : ArrayView[PoolSpec]
  priv effects : PlayableEffects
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
/// Whether the score is over, by itself or because its performance was started to end
/// here. `end` then has where that was.
pub fn PlayableScore::capture_end(
  self : PlayableScore,
  end : EndPosition,
) -> Bool {
  let { clock, compiled: { until, .. }, .. } = @session.owner(self.source)
  let is_over = self.stop >= 0L && clock.tick() >= self.stop
  if clock.sample() >= until {
    // The tempo changes only between blocks, and this is asked after each.
    let after = (clock.sample() - until) * clock.tempo().milli_bpm().to_int64()
    let tick = clock.tick() - after
    if !is_over || tick < self.stop {
      end.sample = until
      end.cycle = tick.to_double() / clock.ticks_per_cycle().to_double()
      return true
    }
  }
  if is_over {
    end.sample = clock.sample_at_tick(self.stop)
    end.cycle = @read.end_cycle(@session.program(self.source))
  }
  is_over
}

///|
/// A part of a song that plays now.
pub(all) struct PlayingPart {
  /// As the song writes it: its `part_id`, or else its name.
  id : String
  /// The cycle of its section that it is in, from 0, which is what `loopCycle` takes.
  cycle : Int64
}

///|
/// The parts that play at the next unrendered sample, as the song lists them. A pattern has
/// none. Allocates, so it is not for the audio thread.
pub fn PlayableScore::playing_parts(self : PlayableScore) -> Array[PlayingPart] {
  let program = @session.program(self.source)
  let tick = @session.owner(self.source).clock.tick()
  let parts = []
  for part in 0..<@read.part_count(program) {
    if @read.part_cycle(program, part, tick) is Some(cycle) {
      parts.push({
        id: @identity.decode_name(@read.part_id(program, part)),
        cycle,
      })
    }
  }
  parts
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
  tempo : @meter.Tempo,
  sounds~ : ReadOnlyArray[PoolSpec],
  effects~ : PlayableEffects,
) -> PlayableScore raise FitError {
  let candidate = input.0
  let owner = @session.owner(candidate)
  let program = @session.program(candidate)
  guard @read.fits_tempo(program, tempo) else { raise RepeatShorterThanBlock }
  let stop = @read.stop_tick(program, owner.clock.grid())
  guard stop != @read.END_OUT_OF_RANGE else { raise SongEndOutOfRange }
  if first_block_reads(program, sounds) > @read.READ_LIMIT.to_int64() {
    raise FitError::EvaluationLimit
  }
  { source: candidate, tempo, stop, sounds: sounds[:], effects, }
}

///|
pub fn PlayableScore::with_tempo(
  self : PlayableScore,
  tempo : @meter.Tempo,
) -> PlayableScore raise FitError {
  guard @read.fits_tempo(@session.program(self.source), tempo) else {
    raise RepeatShorterThanBlock
  }
  { ..self, tempo, }
}

///|
pub fn PlayableScore::tempo(self : PlayableScore) -> @meter.Tempo {
  self.tempo
}

///|
pub fn comparison(
  _key : @port.Key,
  next : Exchange,
) -> @port.Pair raise ReplaceError {
  let m = next.score.source
  guard @read.current(@session.owner(m).compiled.run) is Some(base) else {
    raise ArrangementChanged
  }
  { base, next: @session.program(m), }
}

///|
/// Play it from the beginning, on a scheduler that was reset and has its sounds.
fn PlayableScore::begin(self : PlayableScore, owner : PatternScheduler) -> Unit {
  owner.clock.set_tempo(self.tempo)
  @session.restart(self.source)
  self.install(owner)
}

///|
fn PlayableScore::install(
  self : PlayableScore,
  owner : PatternScheduler,
) -> Unit {
  owner.compiled.install(self.stop, @session.catalog(self.source))
}

///|
/// Play the score that the scheduler took last once more, from the beginning. Allocates
/// nothing.
pub fn PlayableScore::restart(self : PlayableScore) -> Unit {
  let owner = @session.owner(self.source)
  guard owner.mix.effects.playing.program is Some(program) &&
    physical_equal(program, @session.program(self.source)) else {
    abort("the scheduler has the sounds of another score")
  }
  owner.reset_transport()
  self.begin(owner)
}

///|
/// Silence the old performance before retiring any of its bindings.
pub fn PatternScheduler::reset_transport(self : PatternScheduler) -> Unit {
  self.mix.silence(self.compiled.pools)
  self.compiled.reset()
  self.clock.reset()
  self.rejected_notes = 0
}

///|
/// Go on to the sample `at` of a score that was just begun, as if nothing had started
/// before.
fn PatternScheduler::skip_to(self : PatternScheduler, at : Int64) -> Unit {
  while self.clock.sample() < at {
    let count = (at - self.clock.sample()).min(2147483647L)
    guard self.clock.advance(count.to_int().reinterpret_as_uint()) is Completed else {
      abort("a score starts past the end of the transport")
    }
  }
}

///|
/// Where a score has to start to be heard from the sample `at` on, a multiple of the
/// block, as from its beginning: at the first block in which a note starts that is written
/// to last until `at` or beyond, or in which one of `sections` plays, whose number is then
/// given too. That is `at` itself without any. Ends what plays.
///
/// It looks at all blocks from the beginning on: the score finds what plays at a moment,
/// but a note can last longer than the part or the cycle that it was written in.
pub fn PlayableScore::start_for(
  self : PlayableScore,
  at : Int64,
  sections~ : ArrayView[Int32],
) -> (Int64, Int32?) {
  let owner = @session.owner(self.source)
  let { compiled: { run, .. }, block_frames, .. } = owner
  owner.reset_transport()
  self.begin(owner)
  defer owner.reset_transport()
  let size = block_frames.count().to_int64()
  let width = owner.clock.grid().block_ticks(block_frames, self.tempo)
  let until = at / size * width
  let span = @read.span()
  for block = 0L; block * size < at; block = block + 1L {
    let found = (block * size, None)
    // What cannot be read here cannot be played from here on either, as in the whole.
    guard @read.begin_block(run, block * width, self.tempo) is Completed else {
      return found
    }
    let mut section = None
    while @read.next_member(run) {
      let notes = @read.notes(run)
      for i in 0..<@read.note_count(notes) {
        guard @read.is_onset(notes, i) else { continue }
        if @read.project_span(notes, i, span) is Exhausted ||
          @read.finish_tick(span) >= until {
          return found
        }
      }
      if !sections.is_empty() {
        // A pattern is one section.
        let part = @read.part_index(notes).unwrap_or(0)
        let its_section = self.effects.sections[part]
        if sections.contains(its_section) {
          section = Some(its_section)
        }
      }
    }
    if section is Some(_) {
      return (block * size, section)
    }
  }
  (at, None)
}

///|
/// An effect that is another one after it slept, as its past is no silence.
pub(all) struct Sleeper {
  section : Int32
  /// The samples until it surely sleeps, once its section and the notes of it are over.
  awake : Int64
  /// The samples after which nothing of it is as it is because of what was before them,
  /// nor is whether it sleeps.
  forgets : Int64
}

///|
/// How early to start, at `from` or before it, so that what is heard from `at` up to `until`
/// has each of `sleepers` awake when it is so in the whole score. `from` is a multiple of the
/// block, as what it gives. Ends what plays.
///
/// One that is not over its last section when that comes back goes on, and knows what was
/// before. So if it can still be awake then, the end of that section is played too, and
/// enough before it. After a longer pause it starts anew in any case.
pub fn PlayableScore::start_awake(
  self : PlayableScore,
  from : Int64,
  at~ : Int64,
  until~ : Int64?,
  sleepers~ : ArrayView[Sleeper],
) -> Int64 {
  guard !sleepers.is_empty() && from > 0L else { return from }
  let owner = @session.owner(self.source)
  let { compiled: { run, .. }, block_frames, .. } = owner
  owner.reset_transport()
  self.begin(owner)
  defer owner.reset_transport()
  let size = block_frames.count().to_int64()
  let width = owner.clock.grid().block_ticks(block_frames, self.tempo)
  let span = @read.span()
  // Of each sleeper: the block after the last one in which its section or a note of it
  // plays, or 0 before the first.
  let ends = FixedArray::make(sleepers.length(), 0L)
  // When each pause is over in which one of them may stay awake, and how early to start for
  // that.
  let pauses : Array[(Int64, Int64)] = []
  let add = (i : Int32, back : Int64) => {
    let over = ends[i] * size
    let { awake, forgets, .. } = sleepers[i]
    if ends[i] > 0L && over < back && back - over <= awake {
      pauses.push((back, (over - forgets).max(0L) / size * size))
    }
  }
  let last = until.unwrap_or(at)
  let mut block = 0L
  while block * size < last &&
        @read.begin_block(run, block * width, self.tempo) is Completed {
    while @read.next_member(run) {
      let notes = @read.notes(run)
      let section = self.effects.sections[@read.part_index(notes).unwrap_or(0)]
      for i, sleeper in sleepers {
        guard sleeper.section == section else { continue }
        add(i, block * size)
        ends[i] = ends[i].max(block + 1L)
        for note in 0..<@read.note_count(notes) {
          guard @read.is_onset(notes, note) &&
            @read.project_span(notes, note, span) is Completed else {
            continue
          }
          ends[i] = ends[i].max(@read.finish_tick(span) / width + 1L)
        }
      }
    }
    block += 1L
  }
  if until is None {
    // Nobody knows what is heard after `at`, so they may come back at once.
    for i in 0..<sleepers.length() {
      add(i, at + 1L)
    }
  }
  // To start earlier can be to start in the pause before.
  let mut from = from
  for i in pauses.length()>..0 {
    let (back, start) = pauses[i]
    if back > from {
      from = from.min(start)
    }
  }
  from
}

///|
pub fn PlayableScore::sounds(self : PlayableScore) -> ArrayView[PoolSpec] {
  self.sounds
}

///|
pub fn PlayableScore::effects(self : PlayableScore) -> PlayableEffects {
  self.effects
}

///|
/// The seconds until what turns others down by `.duck` is over.
pub fn PatternScheduler::duck_tail(self : PatternScheduler) -> Double {
  self.mix.duck_envelope.tail()
}

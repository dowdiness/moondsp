///|
/// Another score for its scheduler, with the sounds and effects that it needs, ready to
/// play. It goes on with what plays now, so it is out of date once another one is taken.
struct Exchange {
  score : PlayableScore
  /// What it goes on with.
  base : ScoreEffects
  sounds : PoolChange
  effects : EffectChange
}

///|
/// Make what the score needs beside what plays, which this does not touch. `between` is
/// called after each sound and each effect that had to be made, and may render. Allocates,
/// so not on the audio thread.
pub fn PlayableScore::exchange(
  self : PlayableScore,
  between~ : () -> Unit = () => (),
) -> Exchange {
  let owner = @session.owner(self.source)
  let sounds = owner.prepare_pools(self.sounds, between~)
  let effects = owner.prepare_effects(
    @session.program(self.source),
    self.effects,
    between~,
  )
  { score: self, base: owner.mix.effects.playing, sounds, effects, }
}

///|
/// Play it, from its frame `from` on, a multiple of the block, so that what changes in it
/// does so at the same frames as from the beginning. Nothing rings out into it, and no
/// note sounds that started before. From the frame `until` on no note starts, and what
/// sounds rings out.
pub fn Exchange::start(
  self : Exchange,
  entries~ : ReadOnlyArray[Int32],
  from~ : Int64 = 0L,
  until~ : Int64 = NEVER,
) -> Unit {
  let owner = @session.owner(self.score.source)
  guard from >= 0L && from % owner.ctx.block_size.to_int64() == 0L else {
    abort("a score starts at a block")
  }
  owner.reset_transport()
  self.install(entries)
  self.score.begin(owner)
  owner.skip_to(from)
  owner.compiled.until = until.max(0L)
  owner.finish_if_due()
}

///|
/// Take it while no score plays, for `PlayableScore::restart`. What still sounds rings
/// out.
pub fn Exchange::take(self : Exchange, entries~ : ReadOnlyArray[Int32]) -> Unit {
  guard !@session.owner(self.score.source).is_performing() else {
    abort("a score that plays is replaced")
  }
  self.install(entries)
}

///|
fn Exchange::install(self : Exchange, entries : ReadOnlyArray[Int32]) -> Unit {
  let owner = @session.owner(self.score.source)
  guard physical_equal(owner.mix.effects.playing, self.base) else {
    abort("another score was taken since this was prepared")
  }
  // The sounds first, so that no effect is kept for notes that give way.
  self.sounds.commit()
  self.effects.commit()
  owner.compiled.make_room(@session.program(self.score.source))
  owner.compiled.entries = entries
}

///|
/// Whether a score plays that has not come to its end.
fn PatternScheduler::is_performing(self : PatternScheduler) -> Bool {
  let { clock, compiled: { run, stop, .. }, .. } = self
  @read.current(run) is Some(_) &&
  (stop == @read.OPEN_END || clock.tick() < stop)
}

///|
/// Another score that can go on where the one that plays is.
struct Replacement {
  exchange : Exchange
  change : @port.Comparison
}

///|
/// Check the layout and the cost of continuing with the current voices
/// before the host starts loading anything for the new score.
pub fn Exchange::replacement(
  self : Exchange,
  change : @port.Comparison,
) -> Replacement raise ReplaceError {
  let { score, sounds, effects, .. } = self
  guard @read.is_compatible(change.0) else { raise ArrangementChanged }
  let owner = @session.owner(score.source)
  let reads = owner.compiled.required_block_reads(
    @session.program(score.source),
    sounds.pools,
  )
  guard reads + effects.ringing_reads() <= @read.READ_LIMIT.to_int64() else {
    raise EvaluationLimit
  }
  { exchange: self, change, }
}

///|
/// A host callback can start another score during loading. Commit only
/// while this change still applies to the current performance.
pub fn Replacement::commit(
  self : Replacement,
  entries~ : ReadOnlyArray[Int32],
) -> Bool {
  let { exchange, change, } = self
  let { score, .. } = exchange
  let owner = @session.owner(score.source)
  guard @session.replace(score.source, change.0, owner.clock.tick()) else {
    return false
  }
  exchange.install(entries)
  owner.tell_new_effects()
  score.install(owner)
  owner.retime(score.tempo)
  true
}

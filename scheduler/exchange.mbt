///|
/// Another score for its scheduler, with the sounds and effects that it needs, ready to
/// play. It goes on with what plays now, so it is out of date once another one is taken.
struct Exchange {
  score : ExecutableScore
  sounds : PoolChange
  places : PlaceChange
}

///|
/// Make what the score needs beside what plays, which this does not touch. Allocates, so
/// not on the audio thread.
pub fn ExecutableScore::prepare(self : ExecutableScore) -> Exchange {
  let owner = @session.owner(self.source)
  let sounds = owner.prepare_pools(self.sounds)
  let places = owner.prepare_places(@session.program(self.source), self.places)
  { score: self, sounds, places, }
}

///|
/// Play it from the beginning. Nothing rings out into it.
pub fn Exchange::start(self : Exchange) -> Unit {
  let owner = @session.owner(self.score.source)
  owner.reset_transport()
  self.take()
  self.score.begin(owner)
}

///|
/// Take it while no score plays, for `ExecutableScore::restart`. What still sounds rings
/// out.
pub fn Exchange::take(self : Exchange) -> Unit {
  // In this order, as a note that is over by now need not be heard in an effect.
  self.sounds.commit()
  self.places.commit()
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
  let { score, sounds, places, } = self
  guard @read.compatible(change.0) else { raise ArrangementChanged }
  let owner = @session.owner(score.source)
  let reads = owner.compiled.required_block_reads(
    @session.program(score.source),
    sounds.pools,
    mode=LiveReplace,
  )
  guard reads + places.ringing_reads() <= @read.READ_LIMIT.to_int64() else {
    raise EvaluationLimit
  }
  { exchange: self, change, }
}

///|
/// A host callback can start another score during loading. Commit only
/// while this change still applies to the current performance.
pub fn Replacement::commit(self : Replacement) -> Bool {
  let { exchange, change, } = self
  let { score, .. } = exchange
  guard @session.replace(score.source, change.0) else { return false }
  let owner = @session.owner(score.source)
  exchange.take()
  owner.tell_new_places()
  score.install(owner)
  owner.retime(score.tempo)
  true
}

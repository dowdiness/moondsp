///|
/// One pass of a score that repeats, as it sounds in the middle of playing on.
/// The end of a file with it goes on where the file begins.
pub struct Loop {
  sound : Sound
  /// The passes played before it, for what they leave ringing in it.
  settling : Int32
}

///|
/// A score that can be looped.
struct Looping {
  job : Job
  repeating : @plan.Repeating
}

///|
/// Known without playing the score.
pub fn Job::looping(self : Job) -> Looping raise RenderFailure {
  guard self.spec.repeating() is Some(repeating) else { raise NothingRepeats }
  { job: self, repeating, }
}

///|
/// Play the score again, up to the end of the pass that `rendering` shows to be
/// the first one like all later ones. With `log`, write down the notes that
/// start in that pass. A note may last beyond it, and one from before may sound
/// at its start.
pub fn Looping::play(
  self : Looping,
  rendering : Rendering,
  log~ : Bool = false,
) -> Loop raise RenderFailure {
  let { start, end, settling, } = self.repeating.loop_span(
    ring=rendering.tail_frames,
  ) catch {
    @plan.LoopTooLong => raise LoopTooLong
  }
  let { player, cue, info, .. } = self.job.accepted
  let log = if log { Some(OnsetLog(info, from=start, until=end)) } else { None }
  cue.start() catch {
    error => raise RenderFailure::Start(error)
  }
  let rejected = player.rejected_notes()
  player.observe_onsets(
    log.map(log => (at, onset) => log.record(at.to_int(), onset)),
  )
  defer self.job.stop()
  // What only settles is not kept: a long loop would need it several times over.
  let samples : FixedArray[Float] = FixedArray::make((end - start) * 2, 0.0)
  for at = 0; at < end; {
    let size = (end - at).min(BLOCK)
    if player.process(up_to=size) is Some(reason) {
      raise Unplayable(reason)
    }
    if log is Some(log) {
      log.end_block()
    }
    let block = player.output()
    let (left, right) = (block.left, block.right)
    for i in (start - at).clamp(min=0, max=size)..<size {
      samples[(at + i - start) * 2] = left[i]
      samples[(at + i - start) * 2 + 1] = right[i]
    }
    continue at + size
  }
  let dropped = player.rejected_notes() - rejected
  guard dropped == 0 else { raise RejectedNotes(dropped) }
  { sound: Sound(samples[:], log), settling, }
}

///|
/// What the file holds, which is not what the report describes: `rendering`
/// starts from silence, and this does not. The file has every sample times
/// `gain`.
pub fn Loop::to_lines(
  self : Loop,
  rendering : Rendering,
  gain~ : Double = 1.0,
) -> Array[String] {
  let { sound, settling, } = self
  let passes = if settling == 1 { "pass" } else { "passes" }
  let peak = match dbfs(sound.peak * gain) {
    Some(db) => "peaks at \{fixed(db, 1)} dB"
    None => "is silent"
  }
  let lines = [
    "The loop is one pass of \{fixed(sound.frames().to_double() / RATE.to_double(), 3)} s, after \{settling} \{passes} to settle. It \{peak}.",
  ]
  if rendering.cut_ringing {
    lines.push(
      "Warning: the sound rings for over \{@plan.LONGEST_RING.to_int()} s, so the loop may not join exactly.",
    )
  }
  lines
}

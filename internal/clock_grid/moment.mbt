///|
/// How often a turn has started before the one that `cycle` is in, or after. The turn has the
/// cycles from `start` of each `lap`.
fn turn_count(cycle : Int64, start : Int64, lap : Int64) -> Int64 {
  let since = cycle - start
  (since - rotation(since, lap)) / lap
}

///|
/// The cycle that a child plays in `cycle` if it has a turn: the cycles `start..end` of each
/// `lap`. It counts only the cycles of its own turns. After the end of a turn it counts on,
/// until the next one starts.
pub fn cycle_in_turn(
  cycle : Int64,
  start~ : Int64,
  end~ : Int64,
  lap~ : Int64,
) -> Int64 {
  cycle - start - turn_count(cycle, start, lap) * (lap - (end - start))
}

///|
/// Take `time` to the clock of the child in the step that started last, also for a time after
/// its end. There the clock `stops`, or goes on as if the step played alone. With `stops` this
/// is how much of the step has been played by then, and never decreases.
///
/// For the step see `Moment::try_enter_step`. False if an exact number does not fit.
fn Position::try_enter_step(
  time : Position,
  start~ : Int64,
  end~ : Int64,
  total~ : Int64,
  by_cycles~ : Bool,
  stops~ : Bool,
) -> Bool {
  let last_cycle = if by_cycles {
    // The turn before and the one after fit too, and so all between them does.
    guard can_sub(time.cycle, start) &&
      can_sub(time.cycle - start, total) &&
      can_add(time.cycle - start, total) else {
      return false
    }
    let last_cycle = (turn_count(time.cycle, start, total) + 1L) * (end - start) -
      1L
    time.set_cycle(
      cycle_in_turn(time.cycle, start~, end~, lap=total),
      time.num,
      time.den,
    )
    last_cycle
  } else {
    let lap = if compare_slot(time.num, total, time.den, start) < 0 {
      guard time.cycle > MIN_TIME else { return false }
      time.cycle - 1L
    } else {
      time.cycle
    }
    guard time.try_change_rate(
      rate_num=total,
      rate_den=end - start,
      offset=-start,
      anchor=lap,
    ) else {
      return false
    }
    lap
  }
  if stops && time.cycle > last_cycle {
    time.set_cycle(last_cycle + 1L, 0L, 1L)
  }
  true
}

///|
/// A moment on the clock of some pattern. The clock of its child is entered in place. Each
/// way in is false if an exact number does not fit, and then the moment has no meaning.
pub(all) struct Moment {
  /// Where in the pattern it is, and on which side of a boundary there.
  time : Position
  mut side : BoundarySide
  /// The side that it is on where it started. Time runs backwards where `side` is the other.
  mut outer_side : BoundarySide
  /// How far the pattern has come. What only changes the order in which its cycles come,
  /// like `.rev`, does not change this.
  progress : Position
  /// The progress that it had made when it started to play, as in a performance that it came
  /// into later. It is 0 if nothing else is set.
  entry : Position
  /// Whether `progress` and `entry` are asked for. If not, they are not kept.
  mut has_progress : Bool
}

///|
pub fn Moment::Moment() -> Moment {
  {
    time: Position(),
    side: After,
    outer_side: After,
    progress: Position(),
    entry: Position(),
    has_progress: false,
  }
}

///|
/// The moment `at`, where nothing has changed the order yet.
pub fn Moment::start(
  self : Moment,
  at : Position,
  side : BoundarySide,
  has_progress~ : Bool,
) -> Unit {
  self.time.copy_from(at)
  self.side = side
  self.outer_side = side
  self.has_progress = has_progress
  if has_progress {
    self.progress.copy_from(at)
    self.entry.set_cycle(0L, 0L, 1L)
  }
}

///|
pub fn Moment::copy(self : Moment) -> Moment {
  {
    ..self,
    time: self.time.copy(),
    progress: self.progress.copy(),
    entry: self.entry.copy(),
  }
}

///|
/// The cycle that it is in.
pub fn Moment::cycle(self : Moment) -> Int64 {
  self.time.cycle_at(self.side)
}

///|
/// The child plays `rate_num / rate_den` times as fast.
pub fn Moment::try_change_rate(
  self : Moment,
  rate_num~ : Int64,
  rate_den~ : Int64,
) -> Bool {
  self.time.try_change_rate(rate_num~, rate_den~, offset=0L, anchor=0L) &&
  (
    !self.has_progress ||
    (
      self.progress.try_change_rate(rate_num~, rate_den~, offset=0L, anchor=0L) &&
      self.entry.try_change_rate(rate_num~, rate_den~, offset=0L, anchor=0L)
    )
  )
}

///|
/// The child starts `n / d` cycles later: also later after `entry`, which stays as it is.
pub fn Moment::try_delay(self : Moment, n : Int64, d : Int64) -> Bool {
  self.time.try_shift(n, d, subtract=true) &&
  (!self.has_progress || self.progress.try_shift(n, d, subtract=true))
}

///|
/// The child plays each cycle backwards.
pub fn Moment::try_mirror(self : Moment) -> Bool {
  guard self.time.try_mirror(anchor=self.cycle()) else { return false }
  self.side = self.side.flipped()
  true
}

///|
/// The child plays another part of the pattern in this cycle: `offset / pieces` of a cycle
/// further on.
pub fn Moment::try_move(self : Moment, offset : Int64, pieces~ : Int64) -> Bool {
  self.time.try_change_rate(
    rate_num=pieces,
    rate_den=pieces,
    offset~,
    anchor=self.cycle(),
  )
}

///|
/// Whether it is in the step.
pub fn Moment::is_in_step(
  self : Moment,
  start~ : Int64,
  end~ : Int64,
  total~ : Int64,
  by_cycles~ : Bool,
) -> Bool {
  let { time, side, .. } = self
  if by_cycles {
    let cycle = rotation(self.cycle(), total)
    return start <= cycle && cycle < end
  }
  let phase = time.phase_at(side)
  let after_start = compare_slot(phase, total, time.den, start)
  let after_end = compare_slot(phase, total, time.den, end)
  if side is Before {
    after_start > 0 && after_end <= 0
  } else {
    after_start >= 0 && after_end < 0
  }
}

///|
/// The child is in a step: the pieces `start..end` of the `total` equal ones of each cycle.
/// Or, `by_cycles`, it has a turn: the cycles `start..end` of each `total` cycles, and counts
/// only those. A note can sound for longer than that: then all goes on as if the step played
/// alone.
///
/// In a mirrored cycle the pieces come in the other order, each one mirrored: so there the
/// time is mirrored first, and again on the clock of the step.
pub fn Moment::try_enter_step(
  self : Moment,
  start~ : Int64,
  end~ : Int64,
  total~ : Int64,
  by_cycles~ : Bool,
) -> Bool {
  let { time, progress, entry, outer_side, .. } = self
  let is_playing = self.is_in_step(start~, end~, total~, by_cycles~)
  let is_mirrored = self.side != outer_side
  let is_moved = is_mirrored && !by_cycles
  let length = end - start
  let start = if is_moved { total - end } else { start }
  let end = start + length
  if is_mirrored {
    guard time.try_mirror(anchor=self.cycle()) else { return false }
  }
  guard time.try_enter_step(start~, end~, total~, by_cycles~, stops=false) else {
    return false
  }
  if is_mirrored {
    guard time.try_mirror(anchor=time.cycle_at(outer_side)) else {
      return false
    }
  }
  !self.has_progress ||
  (
    progress.try_enter_step(start~, end~, total~, by_cycles~, stops=is_playing) &&
    entry.try_enter_step(start~, end~, total~, by_cycles~, stops=true)
  )
}

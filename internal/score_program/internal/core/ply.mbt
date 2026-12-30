///|
/// The boundary is relative to the whole's first cycle. Its grid is bounded
/// by FINEST_GRID; the clipped endpoint can have a full-width tick grid.
fn compare_boundary(
  position : Position,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Int32 {
  let c = cycle + num / den
  if position.cycle != c {
    position.cycle.compare(c)
  } else {
    compare_slot(position.num, den, position.den, num % den)
  }
}

///|
fn set_boundary(
  position : Position,
  cycle : Int64,
  num : Int64,
  den : Int64,
) -> Unit {
  let phase = num % den
  let g = gcd(phase, den)
  position.set_cycle(cycle + num / den, phase / g, den / g)
}

///|
fn FoundNote::copy_meaning(self : FoundNote, src : FoundNote) -> Unit {
  self.written_as = src.written_as
  self.tone = src.tone
  self.played_by = src.played_by
  self.slice = src.slice
  self.pan = src.pan
  self.route = src.route
  self.frame = src.frame
  self.source_start = src.source_start
  self.reference_count = src.reference_count
  for i in 0..<src.reference_count {
    self.references[i] = src.references[i]
  }
}

///|
/// The boundaries of the copies of one whole: number k is at
/// `cycle + (first + k * step) / den`. A buffer holds one for all of its notes,
/// since wasm-gc would allocate each that is returned.
priv struct Copies {
  mut cycle : Int64
  mut first : Int64
  mut step : Int64
  mut den : Int64
}

///|
fn Copies::Copies() -> Copies {
  { cycle: 0L, first: 0L, step: 0L, den: 1L, }
}

///|
/// Both endpoints came through the same inverse maps. Their LCM divides the
/// path's grid even when they reduced by different factors.
fn Copies::split(self : Copies, note : FoundNote, n : Int32) -> Unit {
  let a = note.starts
  let b = note.ends
  let g = gcd(a.den, b.den)
  let grid = a.den / g * b.den
  let start = a.num * (b.den / g)
  self.cycle = a.cycle
  self.first = start * n.to_int64()
  self.step = (b.cycle - a.cycle) * grid + b.num * (a.den / g) - start
  self.den = grid * n.to_int64()
}

///|
fn Copies::boundary(self : Copies, k : Int32) -> Int64 {
  self.first + k.to_int64() * self.step
}

///|
/// How many of the `n` boundaries from number `from` are passed at `position`, on that
/// side of it.
fn ScoreQuery::boundaries_passed(
  self : ScoreQuery,
  position : Position,
  n~ : Int32,
  from~ : Int32,
  side~ : BoundarySide,
) -> Int32 {
  let copies = self.copies
  let mut low = 0
  let mut high = n
  while low < high {
    self.note_visits += 1
    let mid = (low + high) / 2
    let order = compare_boundary(
      position,
      copies.cycle,
      copies.boundary(from + mid),
      copies.den,
    )
    if order > 0 || (order == 0 && side is After) {
      low = mid + 1
    } else {
      high = mid
    }
  }
  low
}

///|
/// Split each note from `base` into the `n` copies of a `.ply` and keep those that
/// `window` covers. The copies fill the whole, so every note keeps at least one. Counted
/// first and then written from the back, a copy never lands on a note that is still to be
/// read, and no more notes are used than are kept.
fn ScoreQuery::split_notes(
  self : ScoreQuery,
  base : Int32,
  n : Int32,
  window : Window,
) -> Unit {
  let copies = self.copies
  let mut kept = 0
  for i in base..<self.note_count {
    let note = self.notes[i]
    copies.split(note, n)
    let ended = self.boundaries_passed(
      note.seen_from,
      n~,
      from=1,
      side=window.from_side,
    )
    let begun = self.boundaries_passed(
      note.seen_until,
      n~,
      from=0,
      side=window.until_side,
    )
    note.first_copy = ended
    note.copies = begun - ended
    kept += note.copies
  }
  let mut out = base + kept
  for i = self.note_count - 1; i >= base; i = i - 1 {
    let src = self.notes[i]
    copies.split(src, n)
    let first = src.first_copy
    for k = first + src.copies - 1; k >= first; k = k - 1 {
      self.note_visits += 1
      out -= 1
      let note = self.notes[out]
      if out != i {
        note.copy_meaning(src)
      }
      let left = copies.boundary(k)
      let right = copies.boundary(k + 1)
      set_boundary(note.starts, copies.cycle, left, copies.den)
      set_boundary(note.ends, copies.cycle, right, copies.den)
      let begin = if compare_boundary(
          src.seen_from,
          copies.cycle,
          left,
          copies.den,
        ) >
        0 {
        src.seen_from
      } else {
        note.starts
      }
      let finish = if compare_boundary(
          src.seen_until,
          copies.cycle,
          right,
          copies.den,
        ) <
        0 {
        src.seen_until
      } else {
        note.ends
      }
      note.seen_from.copy_from(begin)
      note.seen_until.copy_from(finish)
    }
  }
  self.notes_made += base + kept - self.note_count
  self.note_count = base + kept
}

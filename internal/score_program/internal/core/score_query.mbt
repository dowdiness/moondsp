///|
/// Offsets borrow the queried image. A row is live only until the next query.
/// Voice and slice providers use the same scratch rows as sounding atoms.
struct FoundNote {
  starts : Position
  ends : Position
  seen_from : Position
  seen_until : Position
  mut written_as : Int32
  mut tone : Int32
  mut played_by : Int32
  mut slice : Int32
  mut pan : Int32
  mut route : Int32
  mut frame : Int32
  mut source_start : Double
  /// The copies `ply` keeps, while it runs.
  mut first_copy : Int32
  mut copies : Int32
  references : FixedArray[Int32]
  mut reference_count : Int32
}

///|
/// Default `Pan` from `jux` for row `index`, or `absent` when none applies.
fn default_pan(query : ScoreQuery, index : Int32) -> @control.ControlValue {
  let pan = query.notes[index].pan
  if pan != 0 {
    @control.ControlValue(pan.to_double())
  } else {
    @control.ControlValue::absent()
  }
}

///|
/// Default `Begin` from `slice`/`splice` for row `index`, or `absent`.
fn default_begin(query : ScoreQuery, index : Int32) -> @control.ControlValue {
  let slice = query.notes[index].slice
  if slice != 0 {
    let w = query.image
    @control.ControlValue(w[slice + 5].to_double() / w[slice + 4].to_double())
  } else {
    @control.ControlValue::absent()
  }
}

///|
/// Default `End` from `slice`/`splice` for row `index`, or `absent`.
fn default_end(query : ScoreQuery, index : Int32) -> @control.ControlValue {
  let slice = query.notes[index].slice
  if slice != 0 {
    let w = query.image
    @control.ControlValue(
      (w[slice + 5] + 1).to_double() / w[slice + 4].to_double(),
    )
  } else {
    @control.ControlValue::absent()
  }
}

///|
struct ScoreQuery {
  mut image : FixedArray[Int32]
  mut placement : Int32
  mut occurrence : Int32
  mut lap : Int64
  notes : FixedArray[FoundNote]
  /// Of the row that `.ply` works on.
  copies : Copies
  time : Position
  negative_origin : Position
  mut entry_tick : Int64
  mut ticks : Int64
  mut note_count : Int32
  mut node_visits : Int32
  mut note_visits : Int32
  mut deepest_visit : Int32
  mut notes_made : Int32
}

///|
pub fn query_buffer() -> ScoreQuery {
  let rows = FixedArray::makei(SCORE_ROWS, _ => FoundNote::{
    starts: Position(),
    ends: Position(),
    seen_from: Position(),
    seen_until: Position(),
    written_as: 0,
    tone: 0,
    played_by: 0,
    slice: 0,
    pan: 0,
    route: 0,
    frame: 0,
    source_start: 0.0,
    first_copy: 0,
    copies: 0,
    references: FixedArray::make(DEPTH_LIMIT, 0),
    reference_count: 0,
  })
  {
    image: no_image,
    placement: 0,
    occurrence: -1,
    lap: 0L,
    notes: rows,
    copies: Copies(),
    time: Position(),
    negative_origin: Position(),
    entry_tick: 0L,
    ticks: 1L,
    note_count: 0,
    node_visits: 0,
    note_visits: 0,
    deepest_visit: 0,
    notes_made: 0,
  }
}

///|
fn ScoreQuery::move_note(self : ScoreQuery, from : Int32, to : Int32) -> Unit {
  if from != to {
    let temp = self.notes[to]
    self.notes[to] = self.notes[from]
    self.notes[from] = temp
  }
}

///|
fn reflect_pair(first : Position, second : Position, anchor~ : Int64) -> Unit {
  mirror(first, anchor~)
  mirror(second, anchor~)
  let saved_cycle = first.cycle
  let saved_num = first.num
  let saved_den = first.den
  first.set_cycle(second.cycle, second.num, second.den)
  second.set_cycle(saved_cycle, saved_num, saved_den)
}

///|
/// Reflect both endpoints and reverse their order. The side of a point flips.
fn ScoreQuery::find_mirrored(
  self : ScoreQuery,
  image : FixedArray[Int32],
  child : Int32,
  from_cycle : Int64,
  from_num : Int64,
  from_den : Int64,
  to_cycle : Int64,
  to_num : Int64,
  to_den : Int64,
  before : Bool,
  anchor~ : Int64,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  let scratch = self.time
  scratch.set_cycle(from_cycle, from_num, from_den)
  mirror(scratch, anchor~)
  let reflected_hi_cycle = scratch.cycle
  let reflected_hi_num = scratch.num
  let reflected_hi_den = scratch.den
  scratch.set_cycle(to_cycle, to_num, to_den)
  mirror(scratch, anchor~)
  let base = self.note_count
  let is_point = from_cycle == to_cycle &&
    from_num == to_num &&
    from_den == to_den
  self.find_notes(
    image,
    child,
    scratch.cycle,
    scratch.num,
    scratch.den,
    reflected_hi_cycle,
    reflected_hi_num,
    reflected_hi_den,
    is_point && !before,
    route,
    choice,
    depth + 1,
  )
  for i in base..<self.note_count {
    self.note_visits += 1
    let row = self.notes[i]
    reflect_pair(row.starts, row.ends, anchor~)
    reflect_pair(row.seen_from, row.seen_until, anchor~)
  }
}

///|
/// A positive rate preserves endpoint order.
fn ScoreQuery::find_at_rate(
  self : ScoreQuery,
  image : FixedArray[Int32],
  child : Int32,
  from_cycle : Int64,
  from_num : Int64,
  from_den : Int64,
  to_cycle : Int64,
  to_num : Int64,
  to_den : Int64,
  before : Bool,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  let scratch = self.time
  scratch.set_cycle(from_cycle, from_num, from_den)
  change_rate(scratch, rate_num~, rate_den~, offset~, anchor~)
  let scaled_lo_cycle = scratch.cycle
  let scaled_lo_num = scratch.num
  let scaled_lo_den = scratch.den
  scratch.set_cycle(to_cycle, to_num, to_den)
  change_rate(scratch, rate_num~, rate_den~, offset~, anchor~)
  let base = self.note_count
  self.find_notes(
    image,
    child,
    scaled_lo_cycle,
    scaled_lo_num,
    scaled_lo_den,
    scratch.cycle,
    scratch.num,
    scratch.den,
    before,
    route,
    choice,
    depth + 1,
  )
  for i in base..<self.note_count {
    self.note_visits += 1
    let row = self.notes[i]
    change_rate(
      row.starts,
      rate_num=rate_den,
      rate_den=rate_num,
      offset=-offset,
      anchor~,
    )
    change_rate(
      row.ends,
      rate_num=rate_den,
      rate_den=rate_num,
      offset=-offset,
      anchor~,
    )
    change_rate(
      row.seen_from,
      rate_num=rate_den,
      rate_den=rate_num,
      offset=-offset,
      anchor~,
    )
    change_rate(
      row.seen_until,
      rate_num=rate_den,
      rate_den=rate_num,
      offset=-offset,
      anchor~,
    )
  }
}

///|
pub fn branch_route(
  image : FixedArray[Int32],
  route : Int32,
  index : Int32,
) -> Int32 {
  if route > 0 {
    image[route + index]
  } else {
    route
  }
}

///|
/// Query each overlapping slot of a `TAG_SCRAMBLE` node within `cycle`.
fn ScoreQuery::find_scrambled(
  self : ScoreQuery,
  image : FixedArray[Int32],
  node : Int32,
  child : Int32,
  cycle : Int64,
  span_lo_cycle : Int64,
  span_lo_num : Int64,
  span_lo_den : Int64,
  span_hi_cycle : Int64,
  span_hi_num : Int64,
  span_hi_den : Int64,
  is_point : Bool,
  before : Bool,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  let slots = image[node + 5]
  let total = slots.to_int64()
  let seed = image[node + 6]
  let threshold = score_i64(image, node + 7).reinterpret_as_uint64()
  let scratch = self.time
  scratch.set_cycle(span_lo_cycle, span_lo_num, span_lo_den)
  let first_slot = uniform_slot_index(scratch, slots, before)
  let final_slot = if is_point {
    first_slot
  } else {
    scratch.set_cycle(span_hi_cycle, span_hi_num, span_hi_den)
    uniform_slot_index(scratch, slots, true)
  }
  for i in first_slot..<=final_slot {
    let start = i.to_int64()
    let end = start + 1L
    let start_gcd = gcd(start, total)
    let end_gcd = gcd(end, total)
    let offset = scramble_slot_offset(
      cycle~,
      slot=start,
      slots=total,
      threshold~,
      seed~,
    )
    self.find_at_rate(
      image,
      child,
      if i == first_slot {
        span_lo_cycle
      } else {
        cycle
      },
      if i == first_slot {
        span_lo_num
      } else {
        start / start_gcd
      },
      if i == first_slot {
        span_lo_den
      } else {
        total / start_gcd
      },
      if i == final_slot {
        span_hi_cycle
      } else {
        cycle
      },
      if i == final_slot {
        span_hi_num
      } else {
        end / end_gcd
      },
      if i == final_slot {
        span_hi_den
      } else {
        total / end_gcd
      },
      before,
      rate_num=total,
      rate_den=total,
      offset~,
      anchor=cycle,
      route,
      choice,
      depth,
    )
  }
}

///|
/// A nonempty half-open window or, internally, a single onset (lo == hi).
/// Points let slice and instrument merges sample outside the current fragment
/// without a guessed epsilon or a second implementation of the time maps.
fn ScoreQuery::find_notes(
  self : ScoreQuery,
  image : FixedArray[Int32],
  node : Int32,
  from_cycle : Int64,
  from_num : Int64,
  from_den : Int64,
  to_cycle : Int64,
  to_num : Int64,
  to_den : Int64,
  before : Bool,
  route : Int32,
  choice : Int32,
  depth : Int32,
) -> Unit {
  self.node_visits += 1
  self.deepest_visit = self.deepest_visit.max(depth)
  let tag = image[node]
  let base = self.note_count
  let is_point = from_cycle == to_cycle &&
    from_num == to_num &&
    from_den == to_den
  let child = if image[node + 1] == 0 { 0 } else { image[node + 4] }
  match tag {
    TAG_SILENCE => ()
    TAG_NOTE
    | TAG_CHORD
    | TAG_VOICE
    | TAG_SLICE_INDEX
    | TAG_SEQUENCE
    | TAG_WEIGHTED
    | TAG_REV
    | TAG_EUCLID
    | TAG_EVERY
    | TAG_ITER
    | TAG_LOOP_CYCLE
    | TAG_SCRAMBLE => {
      let scratch = self.time
      scratch.set_cycle(from_cycle, from_num, from_den)
      let initial = scratch.cycle_at(before)
      let mut cycle = initial
      let has_slots = tag == TAG_SEQUENCE ||
        tag == TAG_WEIGHTED ||
        tag == TAG_EUCLID
      let count = if tag == TAG_EUCLID {
        image[node + 2]
      } else {
        image[node + 1]
      }
      let ends = node + 4 + image[node + 1]
      let total = (if tag == TAG_WEIGHTED {
        image[ends + count - 1]
      } else {
        count
      }).to_int64()
      let mut first_slot = if has_slots {
        slot_index(scratch, image, node, before)
      } else {
        0
      }
      scratch.set_cycle(to_cycle, to_num, to_den)
      let last = if is_point { initial } else { scratch.cycle_at(true) }
      while cycle <= last {
        let span_lo_cycle = if cycle == initial { from_cycle } else { cycle }
        let span_lo_num = if cycle == initial { from_num } else { 0L }
        let span_lo_den = if cycle == initial { from_den } else { 1L }
        let span_hi_cycle = if cycle == last { to_cycle } else { cycle + 1L }
        let span_hi_num = if cycle == last { to_num } else { 0L }
        let span_hi_den = if cycle == last { to_den } else { 1L }
        if has_slots {
          scratch.set_cycle(span_hi_cycle, span_hi_num, span_hi_den)
          let final_slot = if is_point {
            first_slot
          } else {
            slot_index(scratch, image, node, true)
          }
          for i in first_slot..<=final_slot {
            self.node_visits += 1
            let start = (if tag == TAG_WEIGHTED && i > 0 {
              image[ends + i - 1]
            } else {
              i
            }).to_int64()
            let end = (if tag == TAG_WEIGHTED {
              image[ends + i]
            } else {
              i + 1
            }).to_int64()
            if tag != TAG_EUCLID || image[node + 5 + i] != 0 {
              let start_gcd = gcd(start, total)
              let end_gcd = gcd(end, total)
              let width = end - start
              self.find_at_rate(
                image,
                if tag == TAG_EUCLID {
                  child
                } else {
                  image[node + 4 + i]
                },
                if i == first_slot {
                  span_lo_cycle
                } else {
                  cycle
                },
                if i == first_slot {
                  span_lo_num
                } else {
                  start / start_gcd
                },
                if i == first_slot {
                  span_lo_den
                } else {
                  total / start_gcd
                },
                if i == final_slot {
                  span_hi_cycle
                } else {
                  cycle
                },
                if i == final_slot {
                  span_hi_num
                } else {
                  end / end_gcd
                },
                if i == final_slot {
                  span_hi_den
                } else {
                  total / end_gcd
                },
                before,
                rate_num=total,
                rate_den=width,
                offset=-start,
                anchor=cycle,
                route,
                0,
                depth + 1,
              )
            }
            if is_point {
              break
            }
          }
          first_slot = 0
        } else if tag == TAG_ITER {
          let steps = image[node + 5].to_int64()
          self.find_at_rate(
            image,
            child,
            span_lo_cycle,
            span_lo_num,
            span_lo_den,
            span_hi_cycle,
            span_hi_num,
            span_hi_den,
            before,
            rate_num=steps,
            rate_den=steps,
            offset=rotation(cycle, steps),
            anchor=cycle,
            route,
            choice,
            depth + 1,
          )
        } else if tag == TAG_LOOP_CYCLE {
          let start = image[node + 5].to_int64()
          let cycles = image[node + 6].to_int64()
          self.find_at_rate(
            image,
            child,
            span_lo_cycle,
            span_lo_num,
            span_lo_den,
            span_hi_cycle,
            span_hi_num,
            span_hi_den,
            before,
            rate_num=1L,
            rate_den=1L,
            offset=loop_offset(cycle, start, cycles),
            anchor=cycle,
            route,
            choice,
            depth + 1,
          )
        } else if tag == TAG_SCRAMBLE {
          self.find_scrambled(
            image,
            node,
            child,
            cycle,
            span_lo_cycle,
            span_lo_num,
            span_lo_den,
            span_hi_cycle,
            span_hi_num,
            span_hi_den,
            is_point,
            before,
            route,
            choice,
            depth + 1,
          )
        } else if tag == TAG_REV {
          self.find_mirrored(
            image,
            child,
            span_lo_cycle,
            span_lo_num,
            span_lo_den,
            span_hi_cycle,
            span_hi_num,
            span_hi_den,
            before,
            anchor=cycle,
            route,
            choice,
            depth + 1,
          )
        } else if tag == TAG_EVERY {
          let branch = if cycle % image[node + 6].to_int64() == 0L {
            1
          } else {
            0
          }
          self.find_notes(
            image,
            image[node + 4 + branch],
            span_lo_cycle,
            span_lo_num,
            span_lo_den,
            span_hi_cycle,
            span_hi_num,
            span_hi_den,
            before,
            branch_route(image, route, branch),
            0,
            depth + 1,
          )
        } else {
          let tones = if tag == TAG_CHORD && choice == 0 {
            image[node + 2] - 1
          } else {
            1
          }
          for i in 0..<tones {
            let row = self.notes[self.note_count]
            self.note_count += 1
            self.notes_made += 1
            row.starts.set_fraction(cycle, 1L)
            row.ends.set_fraction(cycle + 1L, 1L)
            row.seen_from.set_cycle(span_lo_cycle, span_lo_num, span_lo_den)
            row.seen_until.set_cycle(span_hi_cycle, span_hi_num, span_hi_den)
            row.written_as = node
            row.tone = if choice == 0 { i } else { image[choice] }
            row.played_by = 0
            row.pan = 0
            row.slice = 0
            row.route = route
            row.frame = 0
            row.reference_count = 0
          }
        }
        if is_point {
          break
        }
        cycle += 1L
      }
    }
    TAG_STACK | TAG_JUX => {
      let selected = tag == TAG_STACK && choice != 0
      let first = if selected { image[choice] } else { 0 }
      let end = if selected { first + 1 } else { image[node + 1] }
      for i in first..<end {
        let at = self.note_count
        self.find_notes(
          image,
          image[node + 4 + i],
          from_cycle,
          from_num,
          from_den,
          to_cycle,
          to_num,
          to_den,
          before,
          branch_route(image, route, i),
          if selected {
            choice + 1
          } else {
            0
          },
          depth + 1,
        )
        // The routes say the side if there is a value word, `JUX_ON_ROUTES`.
        if tag == TAG_JUX && image[node + 2] == 0 {
          for j in at..<self.note_count {
            self.note_visits += 1
            self.notes[j].pan = 2 * i - 1
          }
        }
      }
    }
    TAG_SHIFT => {
      let shift_num = score_i64(image, node + 5)
      let shift_den = score_i64(image, node + 7)
      let scratch = self.time
      scratch.set_cycle(from_cycle, from_num, from_den)
      subtract(scratch, shift_num, shift_den)
      let lo_cycle = scratch.cycle
      let lo_num = scratch.num
      let lo_den = scratch.den
      scratch.set_cycle(to_cycle, to_num, to_den)
      subtract(scratch, shift_num, shift_den)
      let base = self.note_count
      self.find_notes(
        image,
        child,
        lo_cycle,
        lo_num,
        lo_den,
        scratch.cycle,
        scratch.num,
        scratch.den,
        before,
        route,
        choice,
        depth + 1,
      )
      for i in base..<self.note_count {
        self.note_visits += 1
        let row = self.notes[i]
        add_shift(row.starts, shift_num, shift_den)
        add_shift(row.ends, shift_num, shift_den)
        add_shift(row.seen_from, shift_num, shift_den)
        add_shift(row.seen_until, shift_num, shift_den)
      }
    }
    TAG_FAST | TAG_SLOW =>
      self.find_at_rate(
        image,
        child,
        from_cycle,
        from_num,
        from_den,
        to_cycle,
        to_num,
        to_den,
        before,
        rate_num=rate_numerator(image, node),
        rate_den=rate_denominator(image, node),
        offset=0L,
        anchor=0L,
        route,
        choice,
        depth + 1,
      )
    TAG_PLY => {
      self.find_notes(
        image,
        child,
        from_cycle,
        from_num,
        from_den,
        to_cycle,
        to_num,
        to_den,
        before,
        route,
        choice,
        depth + 1,
      )
      self.ply(base, image[node + 5], is_point, before)
    }
    TAG_SLICE => {
      self.find_notes(
        image,
        image[node + 5],
        from_cycle,
        from_num,
        from_den,
        to_cycle,
        to_num,
        to_den,
        before,
        0,
        0,
        depth + 1,
      )
      let end = self.note_count
      for i in base..<end {
        self.note_visits += 1
        let step = self.notes[i]
        let at = self.note_count
        self.find_notes(
          image,
          child,
          step.starts.cycle,
          step.starts.num,
          step.starts.den,
          step.starts.cycle,
          step.starts.num,
          step.starts.den,
          false,
          route,
          0,
          depth + 1,
        )
        for j in at..<self.note_count {
          self.note_visits += 1
          let row = self.notes[j]
          row.starts.set_cycle(
            step.starts.cycle,
            step.starts.num,
            step.starts.den,
          )
          row.ends.set_cycle(step.ends.cycle, step.ends.num, step.ends.den)
          row.seen_from.set_cycle(
            step.seen_from.cycle,
            step.seen_from.num,
            step.seen_from.den,
          )
          row.seen_until.set_cycle(
            step.seen_until.cycle,
            step.seen_until.num,
            step.seen_until.den,
          )
          row.slice = step.written_as
        }
      }
      for i in end..<self.note_count {
        self.note_visits += 1
        self.move_note(i, base + (i - end))
      }
      self.note_count -= end - base
    }
    TAG_FRAME | TAG_REFERENCE | TAG_DEGRADE | TAG_INSTRUMENTS | TAG_CONTROL => {
      self.find_notes(
        image,
        child,
        from_cycle,
        from_num,
        from_den,
        to_cycle,
        to_num,
        to_den,
        before,
        route,
        choice,
        depth + 1,
      )
      if tag == TAG_CONTROL {
        return
      }
      let mut dst = base
      for i in base..<self.note_count {
        self.note_visits += 1
        let row = self.notes[i]
        match tag {
          TAG_FRAME => {
            row.frame = node
            row.source_start = if image[node + 3] == 4 {
              row.starts.within(score_i64(image, node + 7))
            } else {
              row.starts.numerator().to_double() / row.starts.den.to_double()
            }
          }
          TAG_REFERENCE => {
            row.references[row.reference_count] = node
            row.reference_count += 1
          }
          TAG_DEGRADE =>
            if @random.draw_pair_u53(
                seed=image[node + 5],
                first=row.starts.numerator(),
                second=row.starts.den,
              ) <
              score_i64(image, node + 6).reinterpret_as_uint64() {
              continue
            }
          _ => {
            let at = self.note_count
            self.find_notes(
              image,
              image[node + 5],
              row.starts.cycle,
              row.starts.num,
              row.starts.den,
              row.starts.cycle,
              row.starts.num,
              row.starts.den,
              false,
              0,
              0,
              depth + 1,
            )
            if self.note_count > at {
              row.played_by = self.notes[self.note_count - 1].written_as
            }
            self.note_count = at
          }
        }
        self.move_note(i, dst)
        dst += 1
      }
      self.note_count = dst
    }
    _ => abort("signal in an event position")
  }
}

///|
/// Scheduler-facing unit: a member window already on the material clock.
pub fn find_member_notes(
  query : ScoreQuery,
  material : PartContent,
  index : Int32,
  lo : Position,
  hi : Position,
  entry_tick : Int64,
) -> Unit {
  let image = material.image
  let root = material.root
  query.image = image
  query.placement = material.placement
  query.lap = 0L
  let choices = member_choices(image, image[root + 2 + index])
  query.note_count = 0
  query.notes_made = 0
  query.node_visits = 0
  query.note_visits = 0
  query.deepest_visit = 0
  query.entry_tick = if material.placement == 0 { entry_tick } else { 0L }
  query.ticks = material.ticks
  query.find_notes(
    image,
    image[root],
    lo.cycle,
    lo.num,
    lo.den,
    hi.cycle,
    hi.num,
    hi.den,
    false,
    route_root(image, root),
    choices,
    1,
  )
}

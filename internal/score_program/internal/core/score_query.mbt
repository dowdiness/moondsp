///|
/// A note that a query found, or a slice or a sound that is looked up for one. The buffer
/// uses it again: it is live only until the next query.
struct FoundNote {
  /// Of the whole note.
  starts : Position
  ends : Position
  /// The part of it that the query covers.
  seen_from : Position
  seen_until : Position
  mut written_as : Node
  /// Of a chord, which has a note for each tone.
  mut tone : Int32
  /// What gives it another sound.
  mut played_by : Node?
  mut slice : Node?
  mut route : Route
  mut frame : Node?
  mut source_start : Double
  /// The copies `.ply` keeps, while it runs.
  mut first_copy : Int32
  mut copies : Int32
  /// Room for as many as the score has inside one another.
  mut references : FixedArray[Node]
  mut reference_count : Int32
}

///|
fn FoundNote::FoundNote(depth : Int32) -> FoundNote {
  {
    starts: Position(),
    ends: Position(),
    seen_from: Position(),
    seen_until: Position(),
    written_as: Node(0),
    tone: 0,
    played_by: None,
    slice: None,
    route: no_route,
    frame: None,
    source_start: 0.0,
    first_copy: 0,
    copies: 0,
    references: FixedArray::make(depth, Node(0)),
    reference_count: 0,
  }
}

///|
/// Finds the notes of one member of a score in a window of time. All that it needs is
/// made when it gets the score: see `ScoreQuery::fit`.
struct ScoreQuery {
  mut image : ScoreImage
  /// Where the song has the part that is asked, which part that is, and in which lap.
  mut row : PartRow?
  mut part : Int32?
  mut lap : Int64
  mut notes : FixedArray[FoundNote]
  mut note_count : Int32
  /// Of the note that `.ply` works on.
  copies : Copies
  /// A node at depth d changes only those at d and d + 1, and passes on no other that a
  /// child could change.
  mut windows : FixedArray[Window]
  time : Position
  /// The start of the current part, before 0 on the clock of its song.
  negative_start : Position
  mut entry_tick : Int64
  mut ticks : Int64
  // Work, which the cost of the score is compared with.
  mut node_visits : Int32
  mut note_visits : Int32
  mut deepest_visit : Int32
  mut notes_made : Int32
}

///|
/// One with room for each score that is admitted.
pub fn query_buffer() -> ScoreQuery {
  let query = ScoreQuery()
  query.fit(notes=NOTE_LIMIT, depth=DEPTH_LIMIT)
  query
}

///|
/// Make room for so many notes, from a score that is so deep. It never shrinks, so that only
/// a larger score than before allocates.
fn ScoreQuery::fit(self : ScoreQuery, notes~ : Int32, depth~ : Int32) -> Unit {
  let { notes: made, windows, .. } = self
  let deepest = depth.max(windows.length() - 2)
  if deepest + 2 > windows.length() {
    self.windows = FixedArray::makei(deepest + 2, _ => Window())
    for note in made {
      note.references = FixedArray::make(deepest, Node(0))
    }
  }
  if notes > made.length() {
    self.notes = FixedArray::makei(notes, i => {
      if i < made.length() {
        made[i]
      } else {
        FoundNote(deepest)
      }
    })
  }
}

///|
fn ScoreQuery::ScoreQuery() -> ScoreQuery {
  {
    image: no_image,
    row: None,
    part: None,
    lap: 0L,
    notes: [],
    note_count: 0,
    copies: Copies(),
    windows: FixedArray::makei(2, _ => Window()),
    time: Position(),
    negative_start: Position(),
    entry_tick: 0L,
    ticks: 1L,
    node_visits: 0,
    note_visits: 0,
    deepest_visit: 0,
    notes_made: 0,
  }
}

///|
fn ScoreQuery::clear(self : ScoreQuery) -> Unit {
  self.note_count = 0
  self.image = no_image
}

///|
/// Find the notes of one member between two positions on the clock of its section, or at
/// one moment if they are the same.
pub fn find_member_notes(
  query : ScoreQuery,
  content : PartContent,
  index : Int32,
  from : Position,
  until : Position,
  entry_tick : Int64,
) -> Unit {
  let { image, pattern, row, ticks, .. } = content
  query.image = image
  query.row = row
  query.lap = 0L
  query.note_count = 0
  query.notes_made = 0
  query.node_visits = 0
  query.note_visits = 0
  query.deepest_visit = 0
  query.entry_tick = if row is None { entry_tick } else { 0L }
  query.ticks = ticks
  let window = query.windows[0]
  if from.is_at(until) {
    window.set_moment(from)
  } else {
    window.from.copy_from(from)
    window.from_side = After
    window.until.copy_from(until)
    window.until_side = Before
  }
  query.find_notes(
    image,
    pattern.root(image),
    window,
    pattern.route(image),
    pattern.member_row(image, index).layers(image),
    1,
  )
}

///|
/// Add the notes of `node` in `window` to the buffer.
fn ScoreQuery::find_notes(
  self : ScoreQuery,
  image : ScoreImage,
  node : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  self.node_visits += 1
  self.deepest_visit = self.deepest_visit.max(depth)
  match node.operation(image) {
    Silence => ()
    Note | Chord | Voice | Trigger =>
      self.find_sounds(image, node, window, route, layers)
    Stack => self.find_layers(image, node, window, route, layers, depth)
    Jux => self.find_layers(image, node, window, route, every_layer, depth)
    Sequence | Weighted | Euclid =>
      self.find_steps(image, node, window, route, depth)
    Every => self.find_branch(image, node, window, route, depth)
    Fast => self.find_faster(image, node, window, route, layers, depth)
    Shift => self.find_shifted(image, node, window, route, layers, depth)
    Rev => self.find_mirrored(image, node, window, route, layers, depth)
    Iter => self.find_rotated(image, node, window, route, layers, depth)
    Turns => self.find_turns(image, node, window, route, depth)
    LoopCycle => self.find_looped(image, node, window, route, layers, depth)
    Scramble => self.find_scrambled(image, node, window, route, layers, depth)
    Ply => self.find_repeated(image, node, window, route, layers, depth)
    Degrade => self.find_kept(image, node, window, route, layers, depth)
    Instruments => self.find_replaced(image, node, window, route, layers, depth)
    Retrigger => self.find_retriggered(image, node, window, route, depth)
    Frame => self.find_framed(image, node, window, route, layers, depth)
    Reference => self.find_referenced(image, node, window, route, layers, depth)
    // The route has it.
    Control =>
      self.find_notes(
        image,
        node.child(image, 0),
        window,
        route,
        layers,
        depth + 1,
      )
    Number | Signal => abort("not a pattern of notes")
  }
}

///|
/// A sound is one note in each cycle, as long as the cycle. A chord is one for each tone.
fn ScoreQuery::find_sounds(
  self : ScoreQuery,
  image : ScoreImage,
  node : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
) -> Unit {
  let is_whole_chord = layers.is_every_layer() && node.operation(image) is Chord
  let tones = if is_whole_chord { node.tone_count(image) } else { 1 }
  let first = window.first_cycle()
  let last = window.last_cycle()
  for cycle in first..<=last {
    for tone in 0..<tones {
      let note = self.notes[self.note_count]
      self.note_count += 1
      self.notes_made += 1
      note.starts.set_cycle(cycle, 0L, 1L)
      note.ends.set_cycle(cycle + 1L, 0L, 1L)
      note.seen_from.copy_from(
        if cycle == first {
          window.from
        } else {
          note.starts
        },
      )
      note.seen_until.copy_from(
        if cycle == last {
          window.until
        } else {
          note.ends
        },
      )
      note.written_as = node
      note.tone = if layers.is_every_layer() {
        tone
      } else {
        layers.layer(image)
      }
      note.played_by = None
      note.slice = None
      note.route = route
      note.frame = None
      note.reference_count = 0
    }
  }
}

///|
fn ScoreQuery::find_layers(
  self : ScoreQuery,
  image : ScoreImage,
  stack : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  if !layers.is_every_layer() {
    let layer = layers.layer(image)
    self.find_notes(
      image,
      stack.child(image, layer),
      window,
      route.branch(image, layer),
      layers.below(),
      depth + 1,
    )
    return
  }
  for layer in 0..<stack.child_count(image) {
    self.find_notes(
      image,
      stack.child(image, layer),
      window,
      route.branch(image, layer),
      every_layer,
      depth + 1,
    )
  }
}

///|
/// The steps of each cycle take turns. A child plays one whole cycle in its step.
fn ScoreQuery::find_steps(
  self : ScoreQuery,
  image : ScoreImage,
  steps : Node,
  window : Window,
  route : Route,
  depth : Int32,
) -> Unit {
  let ends = steps.step_ends(image)
  let count = steps.step_count(image)
  let total = ends.end(image, count - 1).to_int64()
  let in_cycle = self.windows[depth]
  let in_step = self.windows[depth + 1]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    let first = step_at(in_cycle.from, image, ends, count, in_cycle.from_side)
    let last = step_at(in_cycle.until, image, ends, count, in_cycle.until_side)
    for step in first..<=last {
      self.node_visits += 1
      guard steps.child_at_step(image, step) is Some(child) else { continue }
      let start = ends.start(image, step).to_int64()
      let end = ends.end(image, step).to_int64()
      in_step.copy_from(in_cycle)
      if step != first {
        in_step.start_at(cycle, start, total)
      }
      if step != last {
        in_step.end_at(cycle, end, total)
      }
      self.find_at_rate(
        image,
        child,
        in_step,
        route.branch(image, step),
        every_layer,
        depth + 2,
        rate_num=total,
        rate_den=end - start,
        offset=-start,
        anchor=cycle,
      )
    }
  }
}

///|
fn ScoreQuery::find_branch(
  self : ScoreQuery,
  image : ScoreImage,
  every : Node,
  window : Window,
  route : Route,
  depth : Int32,
) -> Unit {
  let in_cycle = self.windows[depth]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    let branch = every.branch_in_cycle(image, cycle)
    self.find_notes(
      image,
      every.child(image, branch),
      in_cycle,
      route.branch(image, branch),
      every_layer,
      depth + 1,
    )
  }
}

///|
/// Find the notes of `child`, whose clock goes at another rate from the start of the cycle
/// `anchor`, and `offset` further. It changes `window` into the time of the child.
fn ScoreQuery::find_at_rate(
  self : ScoreQuery,
  image : ScoreImage,
  child : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
  rate_num~ : Int64,
  rate_den~ : Int64,
  offset~ : Int64,
  anchor~ : Int64,
) -> Unit {
  window.change_rate(rate_num~, rate_den~, offset~, anchor~)
  let base = self.note_count
  self.find_notes(image, child, window, route, layers, depth)
  for i in base..<self.note_count {
    self.note_visits += 1
    let { starts, ends, seen_from, seen_until, .. } = self.notes[i]
    undo_rate(starts, rate_num~, rate_den~, offset~, anchor~)
    undo_rate(ends, rate_num~, rate_den~, offset~, anchor~)
    undo_rate(seen_from, rate_num~, rate_den~, offset~, anchor~)
    undo_rate(seen_until, rate_num~, rate_den~, offset~, anchor~)
  }
}

///|
fn ScoreQuery::find_faster(
  self : ScoreQuery,
  image : ScoreImage,
  node : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let inner = self.windows[depth]
  inner.copy_from(window)
  self.find_at_rate(
    image,
    node.child(image, 0),
    inner,
    route,
    layers,
    depth + 2,
    rate_num=node.rate_num(image),
    rate_den=node.rate_den(image),
    offset=0L,
    anchor=0L,
  )
}

///|
/// Each cycle begins one piece later than the last one, and ends with what it left out.
fn ScoreQuery::find_rotated(
  self : ScoreQuery,
  image : ScoreImage,
  iter : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let pieces = iter.iter_pieces(image)
  let in_cycle = self.windows[depth]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    self.find_at_rate(
      image,
      iter.child(image, 0),
      in_cycle,
      route,
      layers,
      depth + 2,
      rate_num=pieces,
      rate_den=pieces,
      offset=rotation(cycle, pieces),
      anchor=cycle,
    )
  }
}

///|
/// One child plays in each cycle, on a clock that stands still in the other ones.
fn ScoreQuery::find_turns(
  self : ScoreQuery,
  image : ScoreImage,
  turns : Node,
  window : Window,
  route : Route,
  depth : Int32,
) -> Unit {
  let ends = turns.step_ends(image)
  let lap = ends.end(image, turns.step_count(image) - 1).to_int64()
  let in_cycle = self.windows[depth]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    let step = turns.turn_in_cycle(image, cycle)
    let own_cycle = @clock_grid.cycle_in_turn(
      cycle,
      start=ends.start(image, step).to_int64(),
      end=ends.end(image, step).to_int64(),
      lap~,
    )
    self.find_at_rate(
      image,
      turns.child(image, step),
      in_cycle,
      route.branch(image, step),
      every_layer,
      depth + 2,
      rate_num=1L,
      rate_den=1L,
      offset=own_cycle - cycle,
      anchor=0L,
    )
  }
}

///|
fn ScoreQuery::find_looped(
  self : ScoreQuery,
  image : ScoreImage,
  loop_cycle : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let start = loop_cycle.loop_start(image)
  let length = loop_cycle.loop_length(image)
  let in_cycle = self.windows[depth]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    self.find_at_rate(
      image,
      loop_cycle.child(image, 0),
      in_cycle,
      route,
      layers,
      depth + 2,
      rate_num=1L,
      rate_den=1L,
      offset=loop_offset(cycle, start, length),
      anchor=cycle,
    )
  }
}

///|
/// Each slot of a cycle plays itself or another one, as it is drawn.
fn ScoreQuery::find_scrambled(
  self : ScoreQuery,
  image : ScoreImage,
  scramble : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let slots = scramble.scramble_slots(image)
  let total = slots.to_int64()
  let in_cycle = self.windows[depth]
  let in_slot = self.windows[depth + 1]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    let first = uniform_slot_index(in_cycle.from, slots, in_cycle.from_side)
    let last = uniform_slot_index(in_cycle.until, slots, in_cycle.until_side)
    for slot in first..<=last {
      let start = slot.to_int64()
      in_slot.copy_from(in_cycle)
      if slot != first {
        in_slot.start_at(cycle, start, total)
      }
      if slot != last {
        in_slot.end_at(cycle, start + 1L, total)
      }
      self.find_at_rate(
        image,
        scramble.child(image, 0),
        in_slot,
        route,
        layers,
        depth + 2,
        rate_num=total,
        rate_den=total,
        offset=scramble.scramble_offset(image, cycle, slot),
        anchor=cycle,
      )
    }
  }
}

///|
/// Each cycle runs backwards.
fn ScoreQuery::find_mirrored(
  self : ScoreQuery,
  image : ScoreImage,
  rev : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let in_cycle = self.windows[depth]
  let mirrored = self.windows[depth + 1]
  for cycle in window.first_cycle()..<=window.last_cycle() {
    in_cycle.take_cycle(window, cycle)
    mirrored.set_mirrored(in_cycle, anchor=cycle)
    let base = self.note_count
    self.find_notes(
      image,
      rev.child(image, 0),
      mirrored,
      route,
      layers,
      depth + 2,
    )
    for i in base..<self.note_count {
      self.note_visits += 1
      let { starts, ends, seen_from, seen_until, .. } = self.notes[i]
      self.mirror_ends(starts, ends, anchor=cycle)
      self.mirror_ends(seen_from, seen_until, anchor=cycle)
    }
  }
}

///|
/// Mirror a piece of time. Its end becomes its start.
fn ScoreQuery::mirror_ends(
  self : ScoreQuery,
  from : Position,
  until : Position,
  anchor~ : Int64,
) -> Unit {
  mirror(from, anchor~)
  mirror(until, anchor~)
  self.time.copy_from(from)
  from.copy_from(until)
  until.copy_from(self.time)
}

///|
fn ScoreQuery::find_shifted(
  self : ScoreQuery,
  image : ScoreImage,
  shift : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let num = shift.shift_num(image)
  let den = shift.shift_den(image)
  let inner = self.windows[depth]
  inner.copy_from(window)
  subtract(inner.from, num, den)
  subtract(inner.until, num, den)
  let base = self.note_count
  self.find_notes(image, shift.child(image, 0), inner, route, layers, depth + 1)
  for i in base..<self.note_count {
    self.note_visits += 1
    let { starts, ends, seen_from, seen_until, .. } = self.notes[i]
    add(starts, num, den)
    add(ends, num, den)
    add(seen_from, num, den)
    add(seen_until, num, den)
  }
}

///|
fn ScoreQuery::find_repeated(
  self : ScoreQuery,
  image : ScoreImage,
  ply : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let base = self.note_count
  self.find_notes(image, ply.child(image, 0), window, route, layers, depth + 1)
  self.split_notes(base, ply.ply_copies(image), window)
}

///|
fn ScoreQuery::find_kept(
  self : ScoreQuery,
  image : ScoreImage,
  degrade : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let base = self.note_count
  self.find_notes(
    image,
    degrade.child(image, 0),
    window,
    route,
    layers,
    depth + 1,
  )
  let mut kept = base
  for i in base..<self.note_count {
    self.note_visits += 1
    if !degrade.drops(image, self.notes[i].starts) {
      self.move_note(i, kept)
      kept += 1
    }
  }
  self.note_count = kept
}

///|
/// `.s` after notes: what its second child has at the start of a note plays it.
fn ScoreQuery::find_replaced(
  self : ScoreQuery,
  image : ScoreImage,
  instruments : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let base = self.note_count
  self.find_notes(
    image,
    instruments.child(image, 0),
    window,
    route,
    layers,
    depth + 1,
  )
  let end = self.note_count
  let moment = self.windows[depth]
  for i in base..<end {
    self.note_visits += 1
    let note = self.notes[i]
    moment.set_moment(note.starts)
    self.find_notes(
      image,
      instruments.child(image, 1),
      moment,
      no_route,
      every_layer,
      depth + 1,
    )
    if self.note_count > end {
      note.played_by = Some(self.notes[self.note_count - 1].written_as)
    }
    self.note_count = end
  }
}

///|
/// The second child supplies trigger timing; the first supplies what sounds.
/// Triggers that carry a sample slice also record their slice step on each note.
fn ScoreQuery::find_retriggered(
  self : ScoreQuery,
  image : ScoreImage,
  node : Node,
  window : Window,
  route : Route,
  depth : Int32,
) -> Unit {
  let base = self.note_count
  self.find_notes(
    image,
    node.child(image, 1),
    window,
    no_route,
    every_layer,
    depth + 1,
  )
  let end = self.note_count
  let moment = self.windows[depth]
  for i in base..<end {
    self.note_visits += 1
    let step = self.notes[i]
    let first = self.note_count
    moment.set_moment(step.starts)
    self.find_notes(
      image,
      node.child(image, 0),
      moment,
      route,
      every_layer,
      depth + 1,
    )
    for j in first..<self.note_count {
      self.note_visits += 1
      let note = self.notes[j]
      note.starts.copy_from(step.starts)
      note.ends.copy_from(step.ends)
      note.seen_from.copy_from(step.seen_from)
      note.seen_until.copy_from(step.seen_until)
      if step.written_as.has_slice(image) {
        note.slice = Some(step.written_as)
      }
    }
  }
  for i in end..<self.note_count {
    self.note_visits += 1
    self.move_note(i, base + (i - end))
  }
  self.note_count -= end - base
}

///|
/// The notes of one text between quotes, with where in it each of them starts.
fn ScoreQuery::find_framed(
  self : ScoreQuery,
  image : ScoreImage,
  frame : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let base = self.note_count
  self.find_notes(
    image,
    frame.child(image, 0),
    window,
    route,
    layers,
    depth + 1,
  )
  for i in base..<self.note_count {
    self.note_visits += 1
    let note = self.notes[i]
    note.frame = Some(frame)
    note.source_start = if frame.has_source_period(image) {
      note.starts.within(frame.source_period(image))
    } else {
      note.starts.numerator().to_double() / note.starts.den.to_double()
    }
  }
}

///|
/// The notes of a pattern that has a name, with where the name is used.
fn ScoreQuery::find_referenced(
  self : ScoreQuery,
  image : ScoreImage,
  reference : Node,
  window : Window,
  route : Route,
  layers : LayerPath,
  depth : Int32,
) -> Unit {
  let base = self.note_count
  self.find_notes(
    image,
    reference.child(image, 0),
    window,
    route,
    layers,
    depth + 1,
  )
  for i in base..<self.note_count {
    self.note_visits += 1
    let note = self.notes[i]
    note.references[note.reference_count] = reference
    note.reference_count += 1
  }
}

///|
fn ScoreQuery::move_note(self : ScoreQuery, from : Int32, to : Int32) -> Unit {
  if from != to {
    let note = self.notes[to]
    self.notes[to] = self.notes[from]
    self.notes[from] = note
  }
}

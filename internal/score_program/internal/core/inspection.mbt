// What tests see of a query. Nodes and routes are numbers here, since only the packages
// beside this one can use their types.

///|
pub fn note(q : ScoreQuery, i : Int32) -> FoundNote {
  q.notes[i]
}

///|
pub fn note_count(q : ScoreQuery) -> Int32 {
  q.note_count
}

///|
pub fn node_visits(q : ScoreQuery) -> Int32 {
  q.node_visits
}

///|
pub fn note_visits(q : ScoreQuery) -> Int32 {
  q.note_visits
}

///|
pub fn notes_made(q : ScoreQuery) -> Int32 {
  q.notes_made
}

///|
pub fn deepest_visit(q : ScoreQuery) -> Int32 {
  q.deepest_visit
}

///|
pub fn control_visits(b : ControlReader) -> Int32 {
  b.visits
}

///|
pub fn age(b : ControlReader) -> Position {
  b.age
}

///|
pub fn position(n : Int64, d : Int64) -> Position {
  let t = Position()
  t.set_fraction(n, d)
  t
}

///|
pub fn position_in_cycle(c : Int64, n : Int64, d : Int64) -> Position {
  let t = Position()
  t.set_cycle(c, n, d)
  t
}

///|
pub fn onset_numerator(t : Position) -> Int64 {
  t.numerator()
}

///|
pub fn components(t : Position) -> (Int64, Int64, Int64) {
  (t.cycle, t.num, t.den)
}

///|
pub fn note_starts(r : FoundNote) -> Position {
  r.starts
}

///|
pub fn note_ends(r : FoundNote) -> Position {
  r.ends
}

///|
pub fn note_seen_from(r : FoundNote) -> Position {
  r.seen_from
}

///|
pub fn note_seen_until(r : FoundNote) -> Position {
  r.seen_until
}

///|
pub fn note_written_as(r : FoundNote) -> Int32 {
  r.written_as.0
}

///|
pub fn note_tone(r : FoundNote) -> Int32 {
  r.tone
}

///|
pub fn note_played_by(r : FoundNote) -> Int32? {
  r.played_by.map(node => node.0)
}

///|
pub fn note_slice(r : FoundNote) -> Int32? {
  r.slice.map(node => node.0)
}

///|
pub fn note_pan(r : FoundNote) -> Int32 {
  r.pan
}

///|
pub fn note_route(r : FoundNote) -> Int32 {
  r.route.0
}

///|
pub fn note_frame(r : FoundNote) -> Int32? {
  r.frame.map(node => node.0)
}

///|
pub fn note_source_start(r : FoundNote) -> Double {
  r.source_start
}

///|
pub fn note_references(r : FoundNote) -> Array[Int32] {
  [
    for i in 0..<r.reference_count => r.references[i].0
  ]
}

///|
pub fn note_reference_count(r : FoundNote) -> Int32 {
  r.reference_count
}

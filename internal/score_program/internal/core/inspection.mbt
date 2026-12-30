///|
pub fn row(q : ScoreQuery, i : Int32) -> ScoreRow {
  q.rows[i]
}

///|
pub fn row_count(q : ScoreQuery) -> Int32 {
  q.used
}

///|
pub fn calls(q : ScoreQuery) -> Int32 {
  q.calls
}

///|
pub fn passes(q : ScoreQuery) -> Int32 {
  q.passes
}

///|
pub fn emitted(q : ScoreQuery) -> Int32 {
  q.emitted
}

///|
pub fn deepest(q : ScoreQuery) -> Int32 {
  q.deepest
}

///|
pub fn visits(b : BusReader) -> Int32 {
  b.visits
}

///|
pub fn age(b : BusReader) -> Position {
  b.age
}

///|
pub fn position(n : Int64, d : Int64) -> Position {
  let t = Position()
  t.set_fraction(n, d)
  t
}

///|
pub fn mixed(c : Int64, n : Int64, d : Int64) -> Position {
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
pub fn row_start(r : ScoreRow) -> Position {
  r.start
}

///|
pub fn row_finish(r : ScoreRow) -> Position {
  r.finish
}

///|
pub fn row_lo(r : ScoreRow) -> Position {
  r.lo
}

///|
pub fn row_hi(r : ScoreRow) -> Position {
  r.hi
}

///|
pub fn row_atom(r : ScoreRow) -> Int32 {
  r.atom
}

///|
pub fn row_tone(r : ScoreRow) -> Int32 {
  r.tone
}

///|
pub fn row_voice(r : ScoreRow) -> Int32 {
  r.voice
}

///|
pub fn row_slice(r : ScoreRow) -> Int32 {
  r.slice
}

///|
pub fn row_pan(r : ScoreRow) -> Int32 {
  r.pan
}

///|
pub fn row_route(r : ScoreRow) -> Int32 {
  r.route
}

///|
pub fn row_frame(r : ScoreRow) -> Int32 {
  r.frame
}

///|
pub fn row_source_start(r : ScoreRow) -> Double {
  r.source_start
}

///|
pub fn row_refs(r : ScoreRow) -> FixedArray[Int32] {
  r.refs
}

///|
pub fn row_ref_count(r : ScoreRow) -> Int32 {
  r.count
}

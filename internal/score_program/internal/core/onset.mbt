///|
/// The sound of row `i`, by `@sound.Sound::code`.
pub fn sound(q : ScoreQuery, i : Int32) -> Int32 {
  let r = q.rows[i]
  let p = if r.voice == 0 { r.atom } else { r.voice }
  q.image[p + 4]
}

///|
pub fn pitch(q : ScoreQuery, i : Int32) -> Double {
  let r = q.rows[i]
  let w = q.image
  if w[r.atom] == TAG_CHORD {
    w[r.atom + 5 + r.tone].to_double()
  } else {
    image_score_i64(w, r.atom + 5).reinterpret_as_double()
  }
}

///|
pub fn source_epoch(q : ScoreQuery) -> Int64 {
  image_score_i64(q.image, 16)
}

///|
pub fn source_atom(q : ScoreQuery, i : Int32) -> Int64 {
  let p = q.rows[i].atom
  image_score_i64(q.image, p + 4 + q.image[p + 2])
}

///|
pub fn source_frame(q : ScoreQuery, i : Int32) -> Int64 {
  let p = q.rows[i].frame
  if p == 0 {
    0L
  } else {
    image_score_i64(q.image, p + 5)
  }
}

///|
pub fn source_start(q : ScoreQuery, i : Int32) -> Double {
  q.rows[i].source_start
}

///|
/// Zero-based part index in the song outline, or `-1` for a standalone pattern.
pub fn occurrence(q : ScoreQuery) -> Int32 {
  q.occurrence
}

///|
/// One-based song repetition count, or `0` for a standalone pattern.
pub fn part_repetition(q : ScoreQuery) -> Int64 {
  if q.occurrence < 0 {
    0L
  } else {
    q.lap + 1L
  }
}

///|
pub fn copy_bindings(
  q : ScoreQuery,
  i : Int32,
  dest : FixedArray[Int64],
) -> Int32 {
  let r = q.rows[i]
  for j in 0..<r.count {
    let p = r.refs[r.count - j - 1] + 5
    for k in 0..<3 {
      dest[j * 3 + k] = image_score_i64(q.image, p + 2 * k)
    }
  }
  r.count
}

///|
pub fn signal_serial(f : Follower, key : @control.Control) -> Int64 {
  let w = f.image
  let mut result = 0L
  for p = -f.route; p != 0; p = w[p] {
    let op = w[p + 1]
    if ends_at(op, key) {
      break
    }
    if sets_key(w, op, key) &&
      w[op] == TAG_CONTROL &&
      control_has_provider(w[op + 1]) {
      let provider = w[op + CONTROL_PROVIDER]
      if w[provider] == TAG_SIGNAL && w[provider + 3] != 0 {
        result = image_score_i64(w, provider + SIGNAL_ATOM)
      }
    }
  }
  result
}

///|
pub fn material_time(
  f : Follower,
  bus : BusReader,
  clock : @transport.Clock,
) -> Double {
  let t = bus.time
  f.locate(t, clock)
  t.c.to_double() + t.num.to_double() / t.den.to_double()
}

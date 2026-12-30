///|
/// The sound of row `i`, by `@palette.Sound::code`.
pub fn sound(q : ScoreQuery, i : Int32) -> Int32 {
  let r = q.notes[i]
  let p = if r.played_by == 0 { r.written_as } else { r.played_by }
  q.image[p + 4]
}

///|
pub fn pitch(q : ScoreQuery, i : Int32) -> Double {
  let r = q.notes[i]
  let w = q.image
  if w[r.written_as] == TAG_CHORD {
    w[r.written_as + 5 + r.tone].to_double()
  } else {
    score_i64(w, r.written_as + 5).reinterpret_as_double()
  }
}

///|
pub fn source_epoch(q : ScoreQuery) -> Int64 {
  score_i64(q.image, 16)
}

///|
pub fn source_atom(q : ScoreQuery, i : Int32) -> Int64 {
  let p = q.notes[i].written_as
  score_i64(q.image, p + 4 + q.image[p + 2])
}

///|
pub fn source_frame(q : ScoreQuery, i : Int32) -> Int64 {
  let p = q.notes[i].frame
  if p == 0 {
    0L
  } else {
    score_i64(q.image, p + 5)
  }
}

///|
pub fn source_start(q : ScoreQuery, i : Int32) -> Double {
  q.notes[i].source_start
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
  let r = q.notes[i]
  for j in 0..<r.reference_count {
    let p = r.references[r.reference_count - j - 1] + 5
    for k in 0..<3 {
      dest[j * 3 + k] = score_i64(q.image, p + 2 * k)
    }
  }
  r.reference_count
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
        result = score_i64(w, provider + SIGNAL_ATOM)
      }
    }
  }
  result
}

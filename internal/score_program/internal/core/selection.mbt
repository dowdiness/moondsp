///|
/// A solo projects the original onset stream. The query and all control
/// routes keep the original score's clocks, seeds and source identities.
struct Solo {
  definition : Int64?
  occurrence : SelectedOccurrence?
}

///|
priv struct SelectedOccurrence {
  placement : Int32
  lap : Int64
  begin : @time.Rational
}

///|
/// The program and the score outline share source order. Convert a
/// selected occurrence to its query address once, before starting the score.
pub fn solo(p : Program, definition : Int64?, part : (Int32, Int64)?) -> Solo? {
  guard part is Some((index, repetition)) else {
    return Some({ definition, occurrence: None, })
  }
  guard is_song(p) &&
    index >= 0 &&
    index < p.count &&
    repetition >= 1L &&
    (repetition == 1L || p.image[14] == 2) else {
    return None
  }
  let placement = p.table + 5 + p.count + 10 * index
  let start = @time.Rational(
    image_score_i64(p.image, placement + 2),
    image_score_i64(p.image, placement + 4),
  )
  let lap = repetition - 1L
  let begin = start.add_checked(
    duration(p).mul_checked(@time.Rational::from_int64(lap)),
  ) catch {
    _ => return None
  }
  guard @transport.reachable(begin) is Some(_) else { return None }
  Some({ definition, occurrence: Some({ placement, lap, begin, }), })
}

///|
pub fn selected_start(p : Program, projection : Solo?) -> @time.Rational? {
  match projection {
    Some({ occurrence: Some(part), .. }) => Some(part.begin)
    _ => first_part(p)
  }
}

///|
pub fn selected_onset(solo : Solo, q : ScoreQuery, index : Int32) -> Bool {
  if solo.occurrence is Some(part) &&
    (part.lap != q.lap || part.placement != q.placement) {
    return false
  }
  let r = q.rows[index]
  guard solo.definition is Some(serial) else { return r.count == 0 }
  for i in 0..<r.count {
    // A reference records reference, binding and definition serials.
    if image_score_i64(q.image, r.refs[i] + 9) == serial {
      return true
    }
  }
  false
}

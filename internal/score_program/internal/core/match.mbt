///|
/// What playback can keep when it goes on with another score.
priv enum Comparison {
  DifferentArrangement
  SameSong
  LoopPredecessors(Predecessors)
}

///|
struct ScoreMatch {
  base : Program
  candidate : Program
  comparison : Comparison
}

///|
/// For each member of a pattern the number of the one that it goes on from, counted from 1,
/// or 0 for one that starts now.
struct Predecessors(FixedArray[UInt16])

///|
pub fn matches_candidate(result : ScoreMatch, candidate : Program) -> Bool {
  physical_equal(result.candidate, candidate)
}

///|
pub fn is_compatible(result : ScoreMatch) -> Bool {
  !(result.comparison is DifferentArrangement)
}

///|
pub fn loop_predecessors(result : ScoreMatch) -> Predecessors? {
  match result.comparison {
    LoopPredecessors(rows) => Some(rows)
    SameSong | DifferentArrangement => None
  }
}

///|
pub fn inherit_ticks(
  predecessors : Predecessors,
  current : FixedArray[Int64],
  next : FixedArray[Int64],
  tick : Int64,
) -> Int32 {
  for i, code in predecessors.0 {
    next[i] = if code == 0 { tick } else { current[code.to_int() - 1] }
  }
  predecessors.0.length()
}

///|
fn compare_names(a : ScoreImage, x : Int32, b : ScoreImage, y : Int32) -> Int32 {
  for i in 0..<a.name_size(x) {
    let order = a[x + i].compare(b[y + i])
    if order != 0 {
      return order
    }
  }
  0
}

///|
/// Compare lengths before payloads. Equal-length comparisons scan at most the shorter address.
/// Offsets only locate the keys in their own slots.
pub fn compare_member_keys(
  a : ScoreImage,
  x : MemberKey,
  b : ScoreImage,
  y : MemberKey,
) -> Int32 {
  let left = x.address(a)
  let right = y.address(b)
  for i in 0..<left.size(a) {
    let order = a[left.0 + i].compare(b[right.0 + i])
    if order != 0 {
      return order
    }
  }
  x.number(a).compare(y.number(b))
}

///|
pub fn compare_scores(base : Program, next : Program) -> ScoreMatch {
  { base, candidate: next, comparison: compare_arrangement(base, next), }
}

///|
fn compare_arrangement(base : Program, next : Program) -> Comparison {
  match (base.image.kind(), next.image.kind()) {
    (Pattern, Pattern) => LoopPredecessors(find_predecessors(base, next))
    (Song, Song) | (RepeatingSong, RepeatingSong) =>
      if is_same_song(base.image, next.image) {
        SameSong
      } else {
        DifferentArrangement
      }
    _ => DifferentArrangement
  }
}

///|
/// Whether two songs have the same parts at the same time. What a part plays can differ.
fn is_same_song(a : ScoreImage, b : ScoreImage) -> Bool {
  guard a.part_count() == b.part_count() else { return false }
  // Only a song that repeats needs the same length to go on.
  guard a.kind() is Song ||
    (
      a.song_length_num() == b.song_length_num() &&
      a.song_length_den() == b.song_length_den()
    ) else {
    return false
  }
  for i in 0..<a.part_count() {
    let left = a.part_by_name(i)
    let right = b.part_by_name(i)
    guard compare_names(a, left.name(a), b, right.name(b)) == 0 &&
      left.start_num(a) == right.start_num(b) &&
      left.start_den(a) == right.start_den(b) &&
      left.end_num(a) == right.end_num(b) &&
      left.end_den(a) == right.end_den(b) else {
      return false
    }
  }
  true
}

///|
/// A member goes on from one that has the same key, the same period and plays the same. If
/// several do, they pair up in the order in which they are written.
fn find_predecessors(base : Program, next : Program) -> Predecessors {
  let a = base.image
  let b = next.image
  let old_ranks = rank_cursor(a, base.playable_words)
  let new_ranks = rank_cursor(b, next.playable_words)
  joint_ranks(old_ranks, new_ranks)
  let old = PatternTable(a.body())
  let new = PatternTable(b.body())
  let old_count = old.member_count(a)
  let new_count = new.member_count(b)
  let predecessors : FixedArray[UInt16] = FixedArray::make(new_count, 0)
  fn old_key(i : Int32) -> MemberKey {
    old.member_row(a, old.member_by_key(a, i)).key()
  }
  fn new_key(j : Int32) -> MemberKey {
    new.member_row(b, new.member_by_key(b, j)).key()
  }
  fn goes_on(i : Int32, j : Int32) -> Bool {
    let left = old.member_row(a, old.member_by_key(a, i))
    let right = new.member_row(b, new.member_by_key(b, j))
    old_ranks.ranks[left.rank_row(a)] == new_ranks.ranks[right.rank_row(b)] &&
    left.has_period_of(a, right, b)
  }
  fn plays_as(j : Int32, other : Int32) -> Bool {
    let left = new.member_row(b, new.member_by_key(b, j))
    let right = new.member_row(b, new.member_by_key(b, other))
    new_ranks.ranks[left.rank_row(b)] == new_ranks.ranks[right.rank_row(b)] &&
    left.has_period_of(b, right, b)
  }
  let mut i = 0
  let mut j = 0
  while i < old_count && j < new_count {
    let order = compare_member_keys(a, old_key(i), b, new_key(j))
    if order < 0 {
      i += 1
      continue
    }
    if order > 0 {
      j += 1
      continue
    }
    // All members with this key, in both scores.
    let mut i_end = i + 1
    while i_end < old_count &&
          compare_member_keys(a, old_key(i), a, old_key(i_end)) == 0 {
      i_end += 1
    }
    let mut j_end = j + 1
    while j_end < new_count &&
          compare_member_keys(b, new_key(j), b, new_key(j_end)) == 0 {
      j_end += 1
    }
    for later in j..<j_end {
      let mut earlier = 0
      for other in j..<later {
        if plays_as(other, later) {
          earlier += 1
        }
      }
      for candidate in i..<i_end {
        if goes_on(candidate, later) {
          if earlier == 0 {
            predecessors[new.member_by_key(b, later)] = (old.member_by_key(
              a, candidate,
            ) +
            1).to_uint16()
            break
          }
          earlier -= 1
        }
      }
    }
    i = i_end
    j = j_end
  }
  Predecessors(predecessors)
}

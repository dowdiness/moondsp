///|
/// Only looping material has an entry tick to inherit. Zero is fresh;
/// 1..256 identify the old dispatch row, independent of candidate order.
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
struct Predecessors(FixedArray[UInt16])

///|
fn copy_comparison(target : ArenaWords, result : ScoreMatch) -> Int32 {
  match result.comparison {
    DifferentArrangement => -1
    SameSong => 0
    LoopPredecessors(rows) => {
      guard rows.0.length() <= MEMBER_LIMIT else {
        abort("too many predecessors")
      }
      put_rows(target, ROWS, rows.0)
      rows.0.length()
    }
  }
}

///|
pub fn matches_candidate(result : ScoreMatch, candidate : Program) -> Bool {
  physical_equal(result.candidate, candidate)
}

///|
pub fn compatible(result : ScoreMatch) -> Bool {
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
  active : FixedArray[Int64],
  inactive : FixedArray[Int64],
  tick : Int64,
) -> Int32 {
  for i, code in predecessors.0 {
    inactive[i] = if code == 0 { tick } else { active[code.to_int() - 1] }
  }
  predecessors.0.length()
}

///|
fn compare_occurrence_ids(
  a : FixedArray[Int32],
  x : Int32,
  b : FixedArray[Int32],
  y : Int32,
) -> Int32 {
  for i in 0..<=((a[x] + 3) / 4) {
    let order = a[x + i].compare(b[y + i])
    if order != 0 {
      return order
    }
  }
  0
}

///|
fn image_member_choices(words : Image, row : Int32) -> Int32 {
  if words[14] == 0 {
    row + 7
  } else {
    row
  }
}

///|
fn image_route_root(words : Image, material : Int32) -> Int32 {
  let n = words[material + 1]
  words[material + 3 + n + (if words[14] == 0 { n } else { 0 })]
}

///|
pub fn compare_scores(base : Program, next : Program) -> ScoreMatch {
  { base, candidate: next, comparison: compare_arrangement(base, next), }
}

///|
fn compare_arrangement(base : Program, next : Program) -> Comparison {
  let a = base.image.writer_words()
  let b = next.image.writer_words()
  if a[14] != b[14] {
    return DifferentArrangement
  }
  fn equal_words(
    lhs : FixedArray[Int32],
    x : Int32,
    rhs : FixedArray[Int32],
    y : Int32,
    count : Int32,
  ) -> Bool {
    for i in 0..<count {
      if lhs[x + i] != rhs[y + i] {
        return false
      }
    }
    true
  }
  if a[14] == 0 {
    let old = rank_cursor(a, base.prefix)
    let candidate = rank_cursor(b, next.prefix)
    joint_ranks(old, candidate)
    let x = a[15]
    let y = b[15]
    let n = a[x + 1]
    let m = b[y + 1]
    let members : FixedArray[UInt16] = FixedArray::make(m, 0)
    let mut i = 0
    let mut j = 0
    while i < n && j < m {
      let previous = a[x + 3 + n + i]
      let left = a[x + 2 + previous]
      let index = b[y + 3 + m + j]
      let right = b[y + 2 + index]
      let k = left + 4
      let l = right + 4
      let order = compare_member_keys(a, k, b, l)
      if order < 0 {
        i += 1
      } else if order > 0 {
        j += 1
      } else {
        let mut i_end = i + 1
        while i_end < n {
          let p_row = a[x + 3 + n + i_end]
          if compare_member_keys(a, k, a, a[x + 2 + p_row] + 4) == 0 {
            i_end += 1
          } else {
            break
          }
        }
        let mut j_end = j + 1
        while j_end < m {
          let c_row = b[y + 3 + m + j_end]
          if compare_member_keys(b, l, b, b[y + 2 + c_row] + 4) == 0 {
            j_end += 1
          } else {
            break
          }
        }
        for q in j..<j_end {
          let c_idx = b[y + 3 + m + q]
          let c_pos = b[y + 2 + c_idx]
          let c_rank = candidate.ranks[b[c_pos + 6]]
          let mut occ = 0
          for prev_q in j..<q {
            let prev_idx = b[y + 3 + m + prev_q]
            let prev_pos = b[y + 2 + prev_idx]
            if candidate.ranks[b[prev_pos + 6]] == c_rank &&
              equal_words(b, prev_pos, b, c_pos, 4) {
              occ += 1
            }
          }
          let mut seen = 0
          for p in i..<i_end {
            let p_idx = a[x + 3 + n + p]
            let p_pos = a[x + 2 + p_idx]
            if old.ranks[a[p_pos + 6]] == c_rank &&
              equal_words(a, p_pos, b, c_pos, 4) {
              if seen == occ {
                members[c_idx] = (p_idx + 1).to_uint16()
                break
              }
              seen += 1
            }
          }
        }
        i = i_end
        j = j_end
      }
    }
    return LoopPredecessors(Predecessors(members))
  }
  let x = a[15] + 5
  let y = b[15] + 5
  let n = a[x - 1]
  let m = b[y - 1]
  guard n == m && (a[14] != 2 || equal_words(a, a[15], b, b[15], 4)) else {
    return DifferentArrangement
  }
  for i in 0..<n {
    let left = x + n + 10 * a[x + i]
    let right = y + m + 10 * b[y + i]
    if compare_occurrence_ids(a, a[left], b, b[right]) != 0 ||
      !equal_words(a, left + 2, b, right + 2, 8) {
      return DifferentArrangement
    }
  }
  SameSong
}

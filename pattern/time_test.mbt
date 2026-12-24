///|
fn span(
  b_num : Int32,
  b_den : Int32,
  e_num : Int32,
  e_den : Int32,
) -> @time.Span {
  @time.Span(r(b_num, b_den), r(e_num, e_den))
}

///|
test "a placement converts spans between a section and the song" {
  let section = @pattern.Placement(
    origin=r(4, 1),
    rate=@pattern.TimeScale(r(2, 1)),
  )
  let section_span = span(1, 2, 3, 2)
  let song_span = span(17, 4, 19, 4)
  assert_eq(section.to_parent_time(section_span), song_span)
  assert_eq(section.to_local_time(song_span), section_span)
}

///|
test "duration: [0, 1) = 1" {
  let ts = span(0, 1, 1, 1)
  inspect(
    ts.length(),
    content=(
      #|1
    ),
  )
}

///|
test "duration: [1/4, 3/4) = 1/2" {
  let ts = span(1, 4, 3, 4)
  inspect(
    ts.length(),
    content=(
      #|1/2
    ),
  )
}

///|
test "shift: [1/4, 3/4) shifted by 2 = [9/4, 11/4)" {
  let ts = span(1, 4, 3, 4).shift(r(2, 1))
  inspect(
    ts,
    content=(
      #|[9/4, 11/4)
    ),
  )
}

///|
test "contains: [0, 1) contains 1/2" {
  let ts = span(0, 1, 1, 1)
  assert_true(ts.contains(r(1, 2)))
}

///|
test "contains: [0, 1) contains 0 (boundary begin)" {
  let ts = span(0, 1, 1, 1)
  assert_true(ts.contains(r(0, 1)))
}

///|
test "contains: [0, 1) does not contain 1 (half-open boundary end)" {
  let ts = span(0, 1, 1, 1)
  assert_false(ts.contains(r(1, 1)))
}

///|
test "contains: [0, 1) does not contain -1" {
  let ts = span(0, 1, 1, 1)
  assert_false(ts.contains(r(-1, 1)))
}

///|
test "intersect: overlapping [0,1) and [1/2,2) = [1/2, 1)" {
  let a = span(0, 1, 1, 1)
  let b = span(1, 2, 2, 1)
  match a.overlap(b) {
    Some(ts) =>
      inspect(
        ts,
        content=(
          #|[1/2, 1)
        ),
      )
    None => abort("expected intersection")
  }
}

///|
test "intersect: disjoint [0,1) and [2,3) = None" {
  let a = span(0, 1, 1, 1)
  let b = span(2, 1, 3, 1)
  debug_inspect(a.overlap(b), content="None")
}

///|
test "intersect: touching [0,1) and [1,2) = None (half-open)" {
  let a = span(0, 1, 1, 1)
  let b = span(1, 1, 2, 1)
  debug_inspect(a.overlap(b), content="None")
}

///|
test "intersect: same arc = same arc" {
  let a = span(0, 1, 1, 1)
  match a.overlap(a) {
    Some(ts) =>
      inspect(
        ts,
        content=(
          #|[0, 1)
        ),
      )
    None => abort("expected intersection")
  }
}

///|
test "intersect: empty intervals never intersect" {
  let empty = span(1, 1, 1, 1)
  let outer = span(0, 1, 2, 1)
  debug_inspect(empty.overlap(empty), content="None")
  debug_inspect(outer.overlap(empty), content="None")
}

///|
test "intersect: contained nonempty arc" {
  let outer = span(0, 1, 2, 1)
  let inner = span(1, 2, 3, 2)
  assert_true(outer.overlap(inner) == Some(inner))
  assert_true(inner.overlap(outer) == Some(inner))
}

///|
test "whole_cycles: single cycle [0,1) = [[0,1)]" {
  let ts = span(0, 1, 1, 1)
  let cycles = ts.whole_cycles()
  inspect(cycles.length(), content="1")
  inspect(
    cycles[0],
    content=(
      #|[0, 1)
    ),
  )
}

///|
test "whole_cycles: multi-cycle [0,3) = 3 cycles" {
  let ts = span(0, 1, 3, 1)
  let cycles = ts.whole_cycles()
  inspect(cycles.length(), content="3")
}

///|
test "whole_cycles: partial [1/4, 7/4) spans 2 cycles" {
  let ts = span(1, 4, 7, 4)
  let cycles = ts.whole_cycles()
  inspect(cycles.length(), content="2")
  // first partial: [1/4, 1)
  inspect(
    cycles[0],
    content=(
      #|[1/4, 1)
    ),
  )
  // second partial: [1, 7/4)
  inspect(
    cycles[1],
    content=(
      #|[1, 7/4)
    ),
  )
}

///|
test "whole_cycles: sub-cycle [1/4, 3/4) = 1 arc" {
  let ts = span(1, 4, 3, 4)
  let cycles = ts.whole_cycles()
  inspect(cycles.length(), content="1")
  inspect(
    cycles[0],
    content=(
      #|[1/4, 3/4)
    ),
  )
}

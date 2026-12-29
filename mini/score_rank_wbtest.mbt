///|
priv struct RankCursor {
  words : FixedArray[Int32]
  cursor : @build.RankCursor
  ranks : FixedArray[Int32]
}

///|
fn joint_ranks(a : RankCursor, b : RankCursor) -> Unit {
  @build.joint_ranks(a.cursor, b.cursor)
}

///|
fn rank_score(text : String) -> RankCursor raise {
  let writer : ScoreWriter = { words: FixedArray::make(16384, -1), used: 0, }
  writer.write_layout(PlaybackInput::text(text).resolve())
  let cursor = @build.rank_cursor(writer.words, writer.used)
  { words: writer.words, cursor, ranks: @build.ranks(cursor), }
}

///|
fn RankCursor::member_count(self : RankCursor) -> Int32 {
  self.words[self.words[15] + 1]
}

///|
fn RankCursor::loop_rank(self : RankCursor, index : Int32) -> Int32 {
  let row = self.words[self.words[15] + 2 + index]
  self.ranks[self.words[row + 6]]
}

///|
/// Verify symmetry of `joint_ranks(a, b)` vs `joint_ranks(b, a)` across all
/// member pairs.
fn check_joint(before : String, after : String) -> Unit raise {
  let a = rank_score(before)
  let b = rank_score(after)
  let n = a.member_count()
  let m = b.member_count()
  joint_ranks(a, b)
  let forward = Array::makei(n * m, idx => {
    a.loop_rank(idx / m) == b.loop_rank(idx % m)
  })
  joint_ranks(b, a)
  for i in 0..<n {
    for j in 0..<m {
      assert_eq(
        a.loop_rank(i) == b.loop_rank(j),
        forward[i * m + j],
        msg="asymmetric joint_ranks: \{before} [\{i}] vs \{after} [\{j}]",
      )
    }
  }
}

///|
test "projected ranks agree with playback independently of keys, sharing and unrelated groups" {
  for
    (a, b, same_first) in [
      ("silence()", "s(\"bd\")", false),
      ("chord(\"C\").rev()", "note(\"60,64,67,72\").rev()", true),
      ("note(\"60\").slow(2)", "note(\"C4\").fast(0.5)", true),
      ("s(\"hh\").gain(0.5)", "s(\"hh\").gain(\"0.5\")", true),
      ("s(\"bd hh\").pan(sine)", "s(\"bd hh\").pan(ramp)", false),
      ("note(\"60 62\").s(\"bass\")", "note(\"60 62\").s(\"piano_c4\")", false),
      ("note(\"60@2 62\")", "note(\"60 62@2\")", false),
      ("s(\"ping\").slice(8,\"0 3\")", "s(\"ping\").slice(8,\"0 2\")", false),
      ("s(\"hh?\")", "s(\"hh\").degradeBy(0.5)", false),
      ("s(\"bd hh\").every(2,rev())", "s(\"bd hh\").every(3,rev())", false),
      ("s(\"bd hh\").jux(rev())", "s(\"bd hh\").jux(fast(2))", false),
      ("stack(stack(s(\"bd\"),s(\"hh\")),s(\"sd\"))", "s(\"bd,hh,sd\")", true),
      (
        "stack(s(\"bd\"),s(\"sd\")).rev().jux(rev())", "stack(s(\"bd\").rev(),s(\"sd\").rev()).jux(rev())",
        false,
      ),
      ("s(\"bd(3,8)\")", "s(\"bd(3,8,1)\")", false),
      ("s(\"bd(2,4)\")", "s(\"bd ~ bd ~\")", true),
      ("s(\"bd(2,4)\")", "s(\"bd(2,4,2)\")", true),
      ("s(\"bd(1,1)\")", "s(\"bd\")", false),
    ] {
    check_joint(a, b)
    let ra = rank_score(a)
    let rb = rank_score(b)
    joint_ranks(ra, rb)
    if ra.member_count() > 0 && rb.member_count() > 0 {
      assert_eq(
        ra.loop_rank(0) == rb.loop_rank(0),
        same_first,
        msg="\{a} vs \{b}",
      )
    } else {
      assert_eq(
        ra.member_count() == rb.member_count(),
        same_first,
        msg="\{a} vs \{b}",
      )
    }
    let wrapped = "stack(note(\"22\"),\{a},s(\"hh\").gain(0.75))"
    check_joint(a, wrapped)
    let rw = rank_score(wrapped)
    joint_ranks(ra, rw)
    for i in 0..<ra.member_count() {
      assert_eq(
        ra.loop_rank(i),
        rw.loop_rank(i + 1),
        msg="\{a} wrapped at \{i}",
      )
    }
  }
}

///|
test "rotated rhythms compare like explicit sequences, including inside transforms" {
  @qc.quick_check_fn_error(
    fn(input : (Byte, Byte, Byte)) raise {
      let steps = 2 + input.0.to_int() % 15
      let pulses = 1 + input.1.to_int() % steps
      let rotation = input.2.to_int() % steps
      let rhythm = @rhythm.Rhythm::euclid(pulses~, steps~, rotation~)
      let sequence = Array::makei(rhythm.steps(), i => {
        if rhythm[i] {
          "bd"
        } else {
          "~"
        }
      }).join(" ")
      let a = "s(\"bd(\{pulses},\{steps},\{rotation})\").every(2,rev())"
      let b = "s(\"\{sequence}\").every(2,rev())"
      check_joint(a, b)
      let x = rank_score(a)
      let y = rank_score(b)
      joint_ranks(x, y)
      x.loop_rank(0) == y.loop_rank(0)
    },
    max_success=40,
  )
}

///|
test "raw overlay concatenation preserves order and duplicates and stops at transforms" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let n = 2 + pair.0.to_int() % 6
      let k = pair.1.to_int() % n
      let notes = Array::makei(n, i => if i == k { "62" } else { "60" })
      let shared = notes.map(n => if n == "60" { "a" } else { "b" }).join(",")
      let a = "let a=note(\"60\");let b=note(\"62\");stack(silence(),\{shared}).jux(rev())"
      let plain = "note(\"\{notes.join(",")}\")"
      let flat = "\{plain}.jux(rev())"
      let left = rank_score(a)
      let right = rank_score("stack(s(\"bd\"),\{flat})")
      joint_ranks(left, right)
      guard left.loop_rank(0) == right.loop_rank(1) else { return false }
      check_joint(a, flat)
      let rf = rank_score(flat)
      joint_ranks(left, rf)
      guard left.loop_rank(0) == rf.loop_rank(0) else { return false }
      notes[k] = "60"
      notes[(k + 1) % n] = "62"
      let shifted = "note(\"\{notes.join(",")}\").jux(rev())"
      check_joint(a, shifted)
      let rs = rank_score(shifted)
      joint_ranks(left, rs)
      guard left.loop_rank(0) != rs.loop_rank(0) else { return false }
      let transformed = "stack(\{plain}.rev(),note(\"60\")).jux(rev())"
      check_joint(a, transformed)
      let rt = rank_score(transformed)
      joint_ranks(left, rt)
      left.loop_rank(0) != rt.loop_rank(0)
    },
    max_success=35,
  )
}

///|
test "logical overlay width is bounded before reading shared operands" {
  for extra in [-1, 0, 1] {
    let graph : MusicGraph = { nodes: [], whole: Map([]), members: [], }
    let leaf = graph.tone(@palette.default_sound, 60)
    let mut layer = leaf
    let parts = []
    for _ in 0..<14 {
      parts.push(layer)
      layer = graph.overlay([layer, layer])
    }
    let root = if extra < 0 {
      graph.overlay(parts)
    } else if extra > 0 {
      graph.overlay([layer, leaf])
    } else {
      layer
    }
    let writer : ScoreWriter = { words: FixedArray::make(128, -1), used: 1, }
    graph.members.push((0, root))
    let result = Ok(graph.write_index(writer, 42)) catch { e => Err(e) }
    if extra > 0 {
      assert_eq(result, Err(OverLimit(Exhausted(Construction, 42))))
      assert_eq(writer.used, 1)
    } else {
      assert_true(result is Ok(_))
      let table = writer.words[writer.used - 1]
      assert_eq(writer.words[table], 2)
      let row = writer.words[table + 2]
      assert_eq(writer.words[row], 1)
      assert_eq(writer.words[row + 3], 16384 + extra)
    }
  }
}

///|
test "a shared overlay and its expanded tree have the same joint rank" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let depth = 1 + pair.0.to_int() % 5
      let pitch = 60 + pair.1.to_int() % 12
      let defs = Array::makei(depth, i => {
        "let x\{i+1}=stack(x\{i},silence(),x\{i});"
      }).join("")
      let left = "let x0=note(\"\{pitch},72\");\{defs}x\{depth}.every(3,rev())"
      let flat = Array::make(1 << depth, "\{pitch},72").join(",")
      let right = "stack(s(\"sd hh\"),note(\"\{flat}\").every(3,rev()),note(\"72\"))"
      let a = rank_score(left)
      let b = rank_score(right)
      joint_ranks(a, b)
      guard a.loop_rank(0) == b.loop_rank(1) else { return false }
      check_joint(left, right)
      true
    },
    max_success=25,
  )
}

///|
test "multi-member chord and stack ranks distinguish every distinct member across the full matrix" {
  for
    (a_src, b_src) in [
      ("chord(\"C\").rev()", "note(\"60,64,67\").rev()"),
      ("stack(stack(s(\"bd\"),s(\"hh\")),s(\"sd\"))", "s(\"bd,hh,sd\")"),
    ] {
    let a = rank_score(a_src)
    let b = rank_score(b_src)
    assert_eq(a.member_count(), b.member_count())
    let n = a.member_count()
    assert_true(n >= 3)
    for reverse in [false, true] {
      if reverse {
        joint_ranks(b, a)
      } else {
        joint_ranks(a, b)
      }
      for i in 0..<n {
        for j in 0..<n {
          assert_eq(
            a.loop_rank(i) == b.loop_rank(j),
            i == j,
            msg="\{a_src} [\{i}] vs \{b_src} [\{j}]",
          )
        }
      }
    }
  }
}

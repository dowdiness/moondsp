///|
fn packed_id(words : FixedArray[Int32], at : Int32) -> String {
  let text = StringBuilder()
  for i in 0..<words[at] {
    let byte = (words[at + 1 + i / 4] >> (24 - 8 * (i % 4))) & 255
    text.write_char(byte.unsafe_to_char())
  }
  text.to_string()
}

///|
test "format_bound_number preserves non-finite and extreme doubles" {
  let nan = 0.0 / 0.0
  assert_eq(format_bound_number(nan), nan.to_string())
  assert_eq(format_bound_number(-1.0e20), (-1.0e20).to_string())
  assert_eq(format_bound_number(1.0e20), 1.0e20.to_string())
}

///|
test "packed identities compare like the compiler's keys at any word boundary" {
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let shared = Array::make(pair.0.to_int() % 12, "p").join("")
      let suffix = ["az", "za", "é", "🎵", ".", "a", "xyzw", "xyzz"]
      let a = @identity.encode_name(shared + suffix[pair.1.to_int() % 8])
      let b = @identity.encode_name(shared + suffix[pair.1.to_int() / 8 % 8])
      let writer = ScoreWriter(FixedArray::make(32, -1))
      let x = writer.append(@layout.name_words(a), 0)
      let y = writer.append(@layout.name_words(b), 0)
      let mut order = 0
      for i in 0..<(y - x) {
        order = writer.words[x + i].compare(writer.words[y + i])
        if order != 0 {
          break
        }
      }
      packed_id(writer.words, x) == a &&
      packed_id(writer.words, y) == b &&
      (order < 0) == (a < b) &&
      (order == 0) == (a == b)
    },
    max_success=100,
  )
}

///|
test "logical overlay width is bounded before reading shared operands" {
  for extra in [-1, 0, 1] {
    let graph : MusicGraph = { nodes: [], whole: Map([]), members: [], }
    let leaf = graph.tone(@palette.default_sound, 60)
    let mut layer = leaf
    let parts = []
    for _ in 0..<18 {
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
    let writer = ScoreWriter(FixedArray::make(128, -1), used=1)
    graph.members.push((0, root))
    let result = Ok(graph.write_index(writer, 42)) catch { e => Err(e) }
    if extra > 0 {
      assert_eq(
        result,
        Err(OverLimit(Exhausted(Construction, at=42, limit=CONSTRUCTION_LIMIT))),
      )
      assert_eq(writer.used, 1)
    } else {
      assert_true(result is Ok(_))
      let table = writer.words[writer.used - 1]
      assert_eq(writer.words[table], 2)
      let row = writer.words[table + 2]
      assert_eq(writer.words[row], 1)
      assert_eq(writer.words[row + 3], CONSTRUCTION_LIMIT + extra)
    }
  }
}

///|
test "a shared route costs one table per fork, not one binding per leaf" {
  let mut pat = @score.note(60.0).gain(@score.saw())
  for _ in 0..<7 {
    pat = @score.stack([pat, pat])
  }
  let expr = pat.expr()
  let expr_writer = ScoreWriter(FixedArray::make(1024, 0), used=16)
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let root = expr_writer.write_pattern_expr(expr, memo)
  // Root pointer, seven pairs of sibling routes, one provider record.
  for capacity in [17, 18, 19] {
    let writer = ScoreWriter(FixedArray::make(capacity, -1), used=1)
    let result = Ok(
      writer.write_routes(root, 0, 42, effects=EffectTable(), section=0),
    ) catch {
      e => Err(e)
    }
    if capacity < 18 {
      assert_eq(
        result,
        Err(OverLimit(Exhausted(CompiledSize, at=42, limit=capacity))),
      )
      continue
    }
    assert_eq(result, Ok(()))
    assert_eq(writer.used, 18)
    let mut route = writer.words[0]
    for _ in 0..<7 {
      assert_eq(writer.words[route], writer.words[route + 1])
      route = writer.words[route]
    }
    assert_eq(route, -15)
  }
}

///|
test "sealed peaks equal direct interval intersections across multiple wraps" {
  @qc.quick_check_fn_error(
    fn(input : (Byte, Byte, Byte, Byte, Bool)) raise {
      let (x, y, z, n, repeat) = input
      let lengths = [1 + x.to_int() % 5, 1 + y.to_int() % 5, 1 + z.to_int() % 5]
      let period = lengths[0] + lengths[1] + lengths[2]
      let sections = lengths.mapi((i, len) => {
        @timeline.Section(
          id=@identity.SectionId::from_name("s\{i}"),
          duration=@time.Rational(len.to_int64(), 16L),
          layers=[
            @timeline.SectionLayer(
              id=@identity.SectionLayerId::main(),
              content=@score.note(60.0),
            ),
          ],
        )
      })
      let tl = @timeline.arrange(sections)
      let song = from_timeline(tl, repeat~)
      let costs = [
        {
          ..@build.empty_cost,
          notes: @build.Amount::fixed(@build.Cost(5)),
          reads: @build.Amount::fixed(@build.Cost(1)),
          depth: 2,
        },
        {
          ..@build.empty_cost,
          notes: @build.Amount::fixed(@build.Cost(1)),
          reads: @build.Amount::fixed(@build.Cost(8)),
          depth: 4,
        },
        {
          ..@build.empty_cost,
          notes: @build.Amount::fixed(@build.Cost(2)),
          reads: @build.Amount::fixed(@build.Cost(2)),
          depth: 1,
        },
      ]
      let audit : ScoreAudit = {
        catalog: @palette.Catalog::standard(),
        analyzer: cost_analyzer(song.words),
        at: 0,
        used: song.used,
        parts: costs,
        comparison: Allowance(Comparison, SCORE_COMPARE_WORDS),
        origins: OriginTable::Programmatic(section_names=[]),
        member_origins: [],
        effects: { written: [], sections: [], },
      }
      for
        width in [period - 1, period, period + 1, 1 + n.to_int() % (4 * period)] {
        let mut events = 0
        let mut reads = 0
        for t in 0..<(2 * period) {
          let mut a = 0
          let mut e = 0
          let mut r = 0
          for _ in 0..<(if repeat { 5 } else { 1 }) {
            for i, len in lengths {
              let b = a + 2 * len
              if a < t + 2 * width && t < b {
                e += costs[i].notes.count.0
                r += costs[i].reads.count.0
              }
              a = b
            }
          }
          events = events.max(e)
          reads = reads.max(r)
        }
        let peak = audit.peak(
            @time.Rational(width.to_int64(), 16L),
            LivePlayback,
          ).peaks
        assert_eq(
          (peak.notes.value.0, peak.reads.value.0, peak.depth),
          (events, reads, 4),
        )
      }
      true
    },
    max_success=200,
  )
}

///|
test "an allowance is spent to the last, and a refusal spends nothing" {
  let allowance = Allowance(Comparison, 10)
  allowance.spend(3, at=1)
  for count in [8, 0x7fff_ffff] {
    let refused = Ok(allowance.spend(count, at=12)) catch { e => Err(e) }
    assert_eq(refused, Err(OverLimit(Exhausted(Comparison, at=12, limit=10))))
    assert_eq(allowance.spent(), 3)
  }
  allowance.spend(7, at=1)
  assert_eq(allowance.spent(), 10)
}

///|
test "a programmatic score that is too deep is refused with the limit" {
  fn nested(depth : Int32) -> @score.Pattern {
    let mut pattern = @score.note(60.0)
    for _ in 0..<depth {
      pattern = @score.sequence([pattern, @score.note(61.0)])
    }
    pattern
  }
  let refused = Ok(from_pattern(nested(PATTERN_EXPR_MAX_DEPTH + 1))) catch {
    e => Err(e)
  }
  guard! refused is Err(problem)
  assert_eq(problem, OverLimit(Nesting(limit=256)))
  assert_eq(problem.message(), "source exceeds nesting depth 256")
}

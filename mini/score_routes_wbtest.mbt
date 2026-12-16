///|
fn routed_value(
  w : FixedArray[Int32],
  route : Int32,
  key : @control.Control,
  time : @time.Rational,
  entered : @time.Rational,
) -> @control.ControlValue raise {
  guard route <= 0 else { fail("branch not selected") }
  sample_bus(@build.bus_reader(), w, route, key, time.num, time.den, entered)
}

///|
test "live entry shifts ramps only; shared aliases preserve their own clocks" {
  let text = "let a=note(\"60\").fadeOut(4).pan(saw.slow(3));stack(a.fast(2),a.rev(),a.slow(2)).gain(0.5)"
  let input = PlaybackInput::text(text)
  guard input.lower() is Pattern(snapshot) else { fail("expected loop") }
  let w = rank_score(text).words
  let routes = @build.route_root(w, w[15])
  assert_true(routes > 0)
  for i in 0..<3 {
    let inner = -w[routes + i]
    assert_eq(w[inner + 1], w[-w[routes] + 1])
    assert_eq(w[w[inner]], w[w[-w[routes]]])
  }
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let delay = @time.Rational(2L * (pair.0.to_int64() % 12L), 1L)
      let t = delay + @time.Rational(pair.1.to_int64() % 49L, 8L)
      let live = snapshot.entered(delay)
      for i in 0..<3 {
        let event = live.query_for_entry(
            i,
            @pattern.TimeSpan(delay, delay + one_cycle),
          )[0]
        for key in [@control.Control::Gain, Pan] {
          let read = event.controls().reader(key).unwrap()
          guard same_sample(
            w,
            w[routes + i],
            key,
            t,
            routed_value(w, w[routes + i], key, t, delay).get(),
            read(t.num, t.den).get(),
          ) else {
            return false
          }
        }
      }
      true
    },
    max_success=60,
  )
}

///|
test "every gates its own branch on rhythm time and jux clears inner pan only" {
  let zero = @time.Rational(0L, 1L)
  let w = rank_score("note(\"60\").gain(saw).every(3,rev()).gain(0.5)").words
  let root = @build.route_root(w, w[15])
  for cycle in -3..<5 {
    let t = @time.Rational::from_int(cycle) + @time.Rational(1L, 4L)
    for i in 0..<2 {
      let value = routed_value(w, w[root + i], Gain, t, one_cycle)
      let expected = if (cycle % 3 == 0) != (i == 1) {
        0.5
      } else if i == 1 {
        0.375
      } else {
        0.125
      }
      assert_eq(value.get(), Some(expected))
    }
  }
  let jux = rank_score("note(\"60\").pan(saw).gain(saw).jux(rev()).pan(0.25)").words
  let table = @build.route_root(jux, jux[15])
  for i in 0..<2 {
    let route = jux[table + i]
    assert_eq(routed_value(jux, route, Pan, zero, zero).get(), Some(0.25))
    assert_eq(
      routed_value(jux, route, Gain, zero, zero).get(),
      Some(i.to_double()),
    )
    assert_eq(jux[jux[-route]], 0)
  }
}

///|
test "a shared route costs one table per fork, not one binding per leaf" {
  let defs = Array::makei(7, i => "let a\{i+1}=stack(a\{i},a\{i});").join("")
  let input = PlaybackInput::text("let a0=note(\"60\").gain(saw);\{defs}a7")
  let tracked = input.resolve()
  guard tracked.score.body is Pattern(id) else { fail("expected loop") }
  let expr : ScoreWriter = { words: FixedArray::make(1024, 0), used: 16, }
  let root = expr.write_expressions(tracked)[id.0]
  // Root pointer, seven pairs of sibling routes, one provider record.
  for capacity in [17, 18, 19] {
    let writer : ScoreWriter = {
      words: FixedArray::make(capacity, -1),
      used: 1,
    }
    let result = Ok(writer.write_routes(root, 0, 42)) catch { e => Err(e) }
    if capacity < 18 {
      assert_eq(result, Err(OverLimit(ScoreCapacity(42))))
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
test "song occurrences reuse the route but each fade starts in its own section" {
  let w = rank_score(
      "song(section(\"v\",4,note(\"60\").fadeIn(2)),part(\"a\",\"v\"),part(\"b\",\"v\"))",
    ).words
  let first = w[15] + 7
  assert_eq(w[first + 1], w[first + 11])
  for row in [first, first + 10] {
    let section = w[row + 1]
    let route = @build.route_root(w, w[section])
    let start = packed_time(w, row + 2)
    let now = if row == first { one_cycle } else { @time.Rational(5L, 1L) }
    let section_time = (now - start) * packed_time(w, section + 1)
    assert_eq(
      routed_value(w, route, Gain, section_time, @time.Rational(0L, 1L)).get(),
      Some(0.5),
    )
  }
}

///|
test "a step provider keeps its own weighted slots outside the event clock" {
  let w = rank_score("s(\"bd\").fast(3).gain(\"0.25@2 ~ 1\").slow(2)").words
  let binding = -@build.route_root(w, w[15])
  let merge = w[binding + 1]
  let path = w[binding + 2]
  assert_eq(w[w[path + 1]], 16)
  assert_eq(w[path], 0)
  assert_eq(w[w[merge + 4]], 15)
  let provider = w[merge + 5]
  assert_eq(w[provider], 14)
  assert_eq(w[w[provider + 5]], 0)
  assert_eq([w[provider + 7], w[provider + 8], w[provider + 9]], [2, 3, 4])
}

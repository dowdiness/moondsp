///|
test "section names and the main layer have the same identity in either notation" {
  let names = ["サビ", "Verse A", "é", ".e9.", "🎼"]
  let ids : Set[String] = Set([])
  for name in names {
    let source = "song(section(\"\{name}\",1,note(\"C4\")),part(\"p\",\"\{name}\"))"
    let mini = @mini.parse_song(source).occurrences()[0].section()
    let typed = @song.section(name, @score.note(60.0))
    assert_eq(mini.id(), typed.id())
    assert_eq(mini.layers()[0].id(), typed.layers()[0].id())
    assert_true(ids.insert_and_check(typed.id().value()))
  }
}

///|
test "adding layers preserves addresses and only numbers repeated entries" {
  let lead = @mini.parse("let lead = note(\"60\").slow(3); lead")
  let beat = @score.sound("bd")
  fn addresses(music : @score.Pattern) -> Array[String] raise {
    music.expr().to_snapshot().pat().entries().map(entry => entry.entry_key())
  }
  let lead_key = addresses(lead)[0]
  assert_eq(addresses(@score.stack([])), [])
  assert_eq(addresses(@score.sequence([])), [])
  assert_eq(addresses(@score.stack([lead])), [lead_key])
  assert_eq(addresses(lead + @score.rest()), [lead_key])
  assert_eq(addresses(@score.rest() + lead), [lead_key])
  assert_eq(addresses(lead + beat)[0], lead_key)
  assert_eq(addresses(beat + lead)[1], lead_key)
  let layers = @score.stack([lead, beat, lead])
  let keys = addresses(layers)
  assert_eq(keys.length(), 3)
  assert_true(keys[0] != keys[2])
  assert_eq(keys, addresses(lead + beat + lead))
  assert_eq(keys, addresses(lead + (beat + lead)))
  assert_eq(keys, addresses(layers.reverse()))
  assert_eq(
    keys,
    layers.expr().to_snapshot().entries().map(entry => entry.pat().entry_key()),
  )
}

///|
test "named entry identities survive reordering and unchanged material stays unchanged" {
  let a = @mini.parse(
      "let a = note(\"60\").slow(3); let b = note(\"72\").slow(4); stack(a,b)",
    )
    .expr()
    .to_snapshot()
    .pat()
    .entries()
  let b = @mini.parse(
      "let a = note(\"60\").slow(3); let b = note(\"74\").slow(4); stack(b,a)",
    )
    .expr()
    .to_snapshot()
    .pat()
    .entries()
  assert_eq(a[0].entry_key(), b[1].entry_key())
  assert_true(a[0].same_content(b[1]))
  assert_eq(a[1].entry_key(), b[0].entry_key())
  assert_false(a[1].same_content(b[0]))
  assert_true(
    a[0].entry_period().map(p => p.cycles()) ==
    Some(@time.Rational::from_int(3)),
  )
  assert_true(
    a[1].entry_period().map(p => p.cycles()) ==
    Some(@time.Rational::from_int(4)),
  )
}

///|
test "silent, filtered and transformed materials retain their entry period" {
  let pat = @mini.parse("note(\"60\").slow(8).degradeBy(1).gain(0.2)")
    .expr()
    .to_snapshot()
    .pat()
  assert_true(
    pat.entry_period().map(p => p.cycles()) == Some(@time.Rational::from_int(8)),
  )
  assert_true(
    pat.filter_map(_ => None).entry_period().map(p => p.cycles()) ==
    pat.entry_period().map(p => p.cycles()),
  )
  let a = @mini.parse("stack(note(\"60\"),note(\"72\")).jux(rev())")
    .expr()
    .to_snapshot()
    .pat()
  let b = @mini.parse("stack(note(\"61\"),note(\"72\")).jux(rev())")
    .expr()
    .to_snapshot()
    .pat()
  assert_eq(a.entries().length(), 1)
  assert_false(a.same_content(b))
}

///|
test "compiled transforms keep stable identities and distinguish their parameters" {
  let pairs = [
    (".gain(0.2)", ".gain(0.3)"),
    (".every(2, rev())", ".every(3, rev())"),
    (".jux(rev())", ".jux(fast(2))"),
    (".degradeBy(0.2)", ".degradeBy(0.3)"),
    (".fast(2)", ".fast(3)"),
  ]
  for (first, second) in pairs {
    let text = "stack(note(\"60\"), note(\"72\"))"
    let a = @mini.parse(text + first).expr().to_snapshot().pat()
    let same = @mini.parse(text + first).expr().to_snapshot().pat()
    let changed = @mini.parse(text + second).expr().to_snapshot().pat()
    assert_true(a.same_content(same))
    assert_false(a.same_content(changed))
  }
}

///|
test "envelope seconds change content without stretching the source period" {
  let text = "note(\"60 64\").slow(3)"
  let base = @mini.parse(text).expr().to_snapshot().pat()
  let shaped = @mini.parse(text + ".attack(2).hold(3).release(8)")
    .expr()
    .to_snapshot()
    .pat()
  assert_true(
    base.entry_period().map(p => p.cycles()) ==
    shaped.entry_period().map(p => p.cycles()),
  )
  assert_false(base.same_content(shaped))
  let arc = @time.Span(@time.Rational::from_int(0), @time.Rational::from_int(3))
  let original = base.query(arc)
  let events = shaped.query(arc)
  assert_eq(events.length(), original.length())
  for i in 0..<events.length() {
    assert_true(events[i].whole == original[i].whole)
    assert_eq(events[i].value.controls.get(Attack), Some(2.0))
    assert_eq(events[i].value.controls.get(Hold), Some(3.0))
    assert_eq(events[i].value.controls.get(Release), Some(8.0))
  }
  for method_name in ["attack", "hold", "release"] {
    ignore(@mini.parse(text + ".\{method_name}(0)"))
    assert_true(
      (Ok(@mini.parse(text + ".\{method_name}(-1)")) catch { e => Err(e) })
      is Err(_),
    )
    assert_true(
      (Ok(@mini.parse(text + ".\{method_name}(86401)")) catch { e => Err(e) })
      is Err(_),
    )
  }
}

///|
test "song section entries keep their binding addresses across reordering" {
  fn keys(body : String) -> Array[String] raise {
    let song = @mini.parse_song(
      "let a = note(\"60\").slow(3); let b = note(\"72\").slow(4); song(section(\"s\",4," +
      body +
      "),part(\"p\",\"s\"))",
    )
    song
    .entries_from(p => try! p.expr().to_snapshot())
    .map(e => e.body().entry_key())
  }

  let forward = keys("stack(a,b)")
  @debug.assert_eq(keys("stack(b,a)"), [forward[1], forward[0]])
}

///|
#derive(Debug)
priv struct SilentStackCase {
  silent_transform : String
  sibling : String
  cycles : Int32
}

///|
impl @feat.Enumerable for SilentStackCase with fn enumerate() {
  let cases : Array[SilentStackCase] = []
  for
    silent_transform in [
      ".every(2, fast(2))", ".jux(rev())", ".degradeBy(0.5)", ".rev()",
    ] {
    for sibling in ["s(\"bd\")", "s(\"bd sd\")", "note(\"60 64\")"] {
      for cycles in 1..<=4 {
        cases.push(SilentStackCase::{ silent_transform, sibling, cycles, })
      }
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "a transformed silent layer leaves its stacked sibling playing" {
  @feat.small_check_error(
    (c : SilentStackCase) => {
      let arc = @time.Span(
        @time.Rational::from_int(0),
        @time.Rational::from_int(c.cycles),
      )
      let phrase = @mini.parse(
        "stack(s(\"~\")" + c.silent_transform + ", " + c.sibling + ")",
      )
      let snapshot = phrase.expr().to_snapshot()
      let entries = snapshot.pat().entries()
      let per_entry = Array::makei(entries.length(), index => {
        snapshot.entry(index).unwrap().query(arc).length()
      })
      let total = per_entry.fold(init=0, (sum, count) => sum + count)
      assert_true(total > 0)
      @debug.assert_eq(total, phrase.events(during=arc).length())
    },
    max_size=48,
  )
}

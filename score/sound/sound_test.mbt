///|
test "staged sample layouts publish only complete immutable prefixes" {
  let buffer = @sound.CatalogBuffer()
  let initial = buffer.snapshot()
  fn stage(i : Int32, name : String, root : Double) -> @sound.LayoutStatus {
    buffer.stage(i, Array::makei(name.length(), j => name[j].to_int()), root)
  }
  for name in ["bd", "triangle"] {
    assert_true(stage(0, name, 60) is ReservedName)
  }
  assert_true(stage(0, "piano_c4", 60) is DuplicateName)
  assert_true(stage(0, "9bad", 60) is InvalidName)
  assert_true(stage(0, "", 60) is InvalidName)
  assert_true(stage(0, "air", 128) is InvalidPitch)
  assert_true(stage(-1, "air", 60) is UnexpectedIndex)
  assert_true(stage(0, "air", 60.5) is Accepted)
  assert_true(stage(1, "air", 69) is DuplicateName)
  assert_true(buffer.commit(1) is BatchRejected)
  assert_true(stage(0, "air", 60.5) is Accepted)
  assert_true(buffer.commit(2) is CountMismatch)
  assert_true(buffer.snapshot().resolve("air") is None)
  assert_true(stage(0, "air", 60.5) is Accepted)
  assert_true(buffer.commit(1) is Accepted)
  let first = buffer.snapshot()
  assert_true(buffer.commit(0) is PrefixMismatch)
  assert_true(stage(0, "air", 60) is PrefixMismatch)
  assert_true(stage(0, "wind", 60.5) is PrefixMismatch)
  assert_true(stage(1, "wind", 69) is UnexpectedIndex)
  let count = @sound.SAMPLE_ENTRIES - initial.samples().length()
  for _ in 0..<2 {
    assert_true(stage(0, "air", 60.5) is Accepted)
    for i in 1..<count {
      assert_true(stage(i, "wind\{i}", 69) is Accepted)
    }
    assert_true(buffer.commit(count) is Accepted)
  }
  assert_true(stage(count, "extra", 69) is UnexpectedIndex)
  assert_true(initial.resolve("air") is None)
  assert_true(first.resolve("wind1") is None)
  assert_eq(first.resolve("air").unwrap().root_pitch().midi(), 60.5)
  assert_true(buffer.snapshot().extends_layout(first))
  assert_eq(buffer.snapshot().samples().length(), @sound.SAMPLE_ENTRIES)
}

///|
test "drums can be constructed directly and all lists every drum once" {
  let expected : Array[@sound.Drum] = [
    @sound.Bd,
    @sound.Sd,
    @sound.Cp,
    @sound.Hh,
    @sound.Oh,
  ]
  assert_eq(@sound.Drum::all(), expected)
  for i, drum in expected {
    // No wildcard: a new variant must also be included in this test's list.
    let index = match drum {
      Bd => 0
      Sd => 1
      Cp => 2
      Hh => 3
      Oh => 4
    }
    assert_eq(index, i)
    assert_eq(@sound.Drum::parse(drum.name()), Some(drum))
  }
}

///|
test "standard instruments have stable slots and resolve through Catalog" {
  let expected : Array[@sound.Instrument] = [
    @sound.Instrument::triangle(),
    @sound.Instrument::bass(),
    @sound.Instrument::pad(),
    @sound.Instrument::pluck(),
    @sound.Instrument::sawtooth(),
  ]
  let standard = @sound.Catalog::standard()
  assert_eq(@sound.Instrument::all(), expected)
  assert_eq(@sound.Instrument::default(), @sound.Instrument::triangle())
  for i, instrument in expected {
    assert_eq(instrument.slot, i)
    assert_eq(instrument.number(), i)
    assert_eq(
      standard.resolve_instrument(instrument.name()[:]),
      Some(instrument),
    )
  }
}

///|
test "host instruments preserve typed errors, share namespace, and keep CatalogBuffer consistent" {
  let standard = @sound.Catalog::standard()
  fn expect_err(
    cat : @sound.Catalog,
    name : String,
    check : (@sound.InstrumentNameError) -> Bool,
  ) -> Unit raise {
    let mut matched = false
    try {
      let _ = cat.add_instrument(name[:])
    } catch {
      e => matched = check(e)
    }
    assert_true(matched)
  }
  expect_err(standard, "bd", e => e is ReservedName("bd"))
  expect_err(standard, "piano_c4", e => e is ReservedName("piano_c4"))
  expect_err(standard, "pluck", e => e is DuplicateName("pluck"))
  expect_err(standard, "9bad", e => e is InvalidIdentifier("9bad"))
  expect_err(standard, "", e => e is InvalidIdentifier(""))

  let with_stone = standard.add_instrument("stone", description="struck plate")
  let stone = with_stone.resolve_instrument("stone").unwrap()
  assert_eq(stone.name, "stone")
  assert_eq(stone.slot, 5)
  assert_eq(stone.description(), "struck plate")
  assert_true(with_stone.extends_layout(standard))
  assert_false(standard.extends_layout(with_stone))
  expect_err(with_stone, "stone", e => e is DuplicateName("stone"))

  let stone_sample = @sound.SampleName::parse("stone").unwrap()
  assert_true(
    with_stone.add(name=stone_sample, root=@pitch.RootPitch(60.0)) is Err(_),
  )
  let buf = @sound.CatalogBuffer(instruments=with_stone.instruments())
  assert_eq(buf.snapshot().resolve_instrument("stone"), Some(stone))
  let stone_codes = Array::makei(5, i => "stone"[i].to_int())
  assert_true(buf.stage(0, stone_codes, 60.0) is DuplicateName)
}

///|
test "catalog slots never move; invalid entries consume no capacity" {
  assert_true(@sound.Catalog::empty().samples().is_empty())
  let standard = @sound.Catalog::standard()
  let buffer = @sound.CatalogBuffer()
  let names = [
    "ping", "burst", "piano_c2", "piano_c4", "piano_c6", "upright_a4", "mbira_e3",
    "mbira_b4", "mbira_fs5", "kalimba_cs5", "kalimba_g5",
  ]
  assert_eq(standard.samples().length(), names.length())
  let root = @pitch.RootPitch(60.5)
  for i, name in names {
    assert_eq(standard.resolve(name).unwrap().number(), i)
    let reserved = @sound.SampleName::parse(name).unwrap()
    assert_true(standard.add(name=reserved, root~) is Err(_))
    assert_true(@sound.Catalog::empty().add(name=reserved, root~) is Err(_))
  }
  for name in ["bd", "bass", "", "2kick", "air.wav", "a b"] {
    assert_true(@sound.SampleName::parse(name) is Err(_))
  }
  let mut current = standard
  for i in names.length()..<@sound.SAMPLE_ENTRIES {
    let name = @sound.SampleName::parse("voice_\{i}").unwrap()
    let codes = Array::makei(name.0.length(), j => name.0[j].to_int())
    assert_true(
      buffer.stage(i - names.length(), codes, root.midi()) is Accepted,
    )
    codes.clear()
    guard current.add(name~, root~) is Ok(next) else {
      fail("refused valid slot")
    }
    assert_true(next.extends_layout(current))
    assert_false(current.extends_layout(next))
    current = next
    assert_eq(current.resolve(name.0).unwrap().number(), i)
    assert_true(current.add(name~, root~) is Err(_))
    assert_true(standard.resolve(name.0) is None)
  }
  let count = @sound.SAMPLE_ENTRIES - names.length()
  assert_true(buffer.commit(count) is Accepted)
  assert_eq(buffer.snapshot().samples(), current.samples())
  for i in 0..<count {
    let name = "voice_\{i + names.length()}"
    let codes = Array::makei(name.length(), j => name[j].to_int())
    assert_true(buffer.stage(i, codes, root.midi()) is Accepted)
  }
  assert_true(buffer.stage(count, [97], root.midi()) is BankFull)
  assert_true(buffer.commit(count) is BatchRejected)
  assert_true(
    current.add(name=@sound.SampleName::parse("overflow").unwrap(), root~)
    is Err(_),
  )
}

///|
test "CatalogBuffer::stage preserves fractional and endpoint roots and rejects invalid roots without mutating published catalog" {
  let buffer = @sound.CatalogBuffer()
  let codes = (name : String) => {
    Array::makei(name.length(), i => name[i].to_int())
  }
  assert_true(buffer.stage(0, codes("low"), 0.0) is Accepted)
  assert_true(buffer.stage(1, codes("frac"), 60.25) is Accepted)
  assert_true(buffer.stage(2, codes("high"), 127.0) is Accepted)
  assert_true(buffer.commit(3) is Accepted)

  let snap = buffer.snapshot()
  assert_eq(snap.resolve("low").unwrap().root_pitch().midi(), 0.0)
  assert_eq(snap.resolve("frac").unwrap().root_pitch().midi(), 60.25)
  assert_eq(snap.resolve("high").unwrap().root_pitch().midi(), 127.0)

  for
    bad in [
      -0.001,
      -1.0,
      127.001,
      128.0,
      @double.not_a_number,
      @double.infinity,
      -@double.infinity,
    ] {
    assert_true(buffer.stage(0, codes("low"), 0.0) is Accepted)
    assert_true(buffer.stage(1, codes("frac"), 60.25) is Accepted)
    assert_true(buffer.stage(2, codes("high"), 127.0) is Accepted)
    assert_true(buffer.stage(3, codes("bad"), bad) is InvalidPitch)
    assert_true(buffer.commit(4) is BatchRejected)
    assert_true(buffer.commit(3) is CountMismatch)
  }
  // Previously published entries remain intact.
  let after = buffer.snapshot()
  assert_eq(after.resolve("bad"), None)
  assert_eq(after.resolve("frac").unwrap().root_pitch().midi(), 60.25)
}

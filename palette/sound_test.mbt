///|
test "staged sample layouts publish only complete immutable prefixes" {
  let buffer = @palette.CatalogBuffer()
  let initial = buffer.snapshot()
  fn stage(i : Int32, name : String, root : Double) -> @palette.LayoutStatus {
    buffer.stage(
      index=i,
      name_codes=Array::makei(name.length(), j => name[j].to_int()),
      root_midi=root,
    )
  }
  assert_true(stage(0, "9bad", 60) is InvalidName)
  assert_true(stage(0, "", 60) is InvalidName)
  assert_true(stage(0, "air", 128) is InvalidPitch)
  assert_true(stage(-1, "air", 60) is UnexpectedIndex)
  assert_true(stage(0, "air", 60.5) is Accepted)
  assert_true(stage(1, "air", 69) is DuplicateName)
  assert_true(buffer.commit(count=1) is BatchRejected)
  assert_true(stage(0, "air", 60.5) is Accepted)
  assert_true(buffer.commit(count=2) is CountMismatch)
  assert_true(buffer.snapshot().find("air") is None)
  assert_true(stage(0, "air", 60.5) is Accepted)
  assert_true(buffer.commit(count=1) is Accepted)
  let first = buffer.snapshot()
  assert_true(buffer.commit(count=0) is PrefixMismatch)
  assert_true(stage(0, "air", 60) is PrefixMismatch)
  assert_true(stage(0, "wind", 60.5) is PrefixMismatch)
  assert_true(stage(1, "wind", 69) is UnexpectedIndex)
  let count = @palette.SAMPLE_ENTRIES - initial.samples().length()
  for _ in 0..<2 {
    assert_true(stage(0, "air", 60.5) is Accepted)
    for i in 1..<count {
      assert_true(stage(i, "wind\{i}", 69) is Accepted)
    }
    assert_true(buffer.commit(count~) is Accepted)
  }
  assert_true(stage(count, "extra", 69) is UnexpectedIndex)
  assert_true(initial.find("air") is None)
  assert_true(first.find("wind1") is None)
  assert_eq(first.find("air").unwrap().root.midi, 60.5)
  assert_true(buffer.snapshot().extends_layout(first))
  assert_eq(buffer.snapshot().samples().length(), @palette.SAMPLE_ENTRIES)
}

///|
test "standard instruments have stable slots and resolve through Catalog" {
  let expected : Array[@palette.Sound] = [
    @palette.kick, @palette.snare, @palette.clap, @palette.closed_hat, @palette.open_hat,
    @palette.triangle, @palette.bass, @palette.pad, @palette.pluck, @palette.sawtooth,
  ]
  let standard = @palette.Catalog::standard()
  assert_eq(@palette.standard_instruments.iter().take(10).collect(), expected)
  assert_eq(@palette.default_sound, @palette.triangle)
  for i, instrument in @palette.standard_instruments {
    assert_eq(instrument.slot, i)
    assert_eq(standard.find(instrument.name()[:]), Some(instrument))
    assert_eq(
      instrument.root.midi,
      match instrument.name() {
        "bass" | "sub" | "acid" | "boom" => 36.0
        "tom" => 45.0
        _ => 60.0
      },
    )
  }
}

///|
test "host instruments preserve typed errors, share namespace, and keep CatalogBuffer consistent" {
  let standard = @palette.Catalog::standard()
  fn expect_err(
    cat : @palette.Catalog,
    name : String,
    check : (@palette.SoundNameError) -> Bool,
  ) -> Unit raise {
    let mut matched = false
    try {
      let _ = cat.add_instrument(name[:])
    } catch {
      e => matched = check(e)
    }
    assert_true(matched)
  }
  expect_err(standard, "9bad", e => e is InvalidIdentifier("9bad"))
  expect_err(standard, "", e => e is InvalidIdentifier(""))

  let with_stone = standard.add_instrument("stone", description="struck plate")
  let stone = with_stone.find("stone").unwrap()
  assert_eq(stone.name(), "stone")
  assert_eq(stone.slot, @palette.standard_instruments.length())
  assert_eq(
    with_stone.instrument(stone).unwrap().description,
    Some("struck plate"),
  )
  assert_true(with_stone.extends_layout(standard))
  assert_false(standard.extends_layout(with_stone))
  expect_err(with_stone, "stone", e => e is DuplicateName("stone"))

  let mut stone_rejected = false
  ignore(with_stone.add_sample("stone", root=@pitch.RootPitch(60.0))) catch {
    @palette.SoundNameError::DuplicateName("stone") => stone_rejected = true
    _ => ()
  }
  assert_true(stone_rejected)
  let buf = @palette.CatalogBuffer(catalog=with_stone)
  assert_eq(buf.snapshot().find("stone"), Some(stone))
  let stone_codes = Array::makei(5, i => "stone"[i].to_int())
  assert_true(
    buf.stage(index=0, name_codes=stone_codes, root_midi=60.0) is DuplicateName,
  )
}

///|
test "catalog slots never move; invalid entries consume no capacity" {
  let standard = @palette.Catalog::standard()
  let buffer = @palette.CatalogBuffer()
  let names = [
    "ping", "burst", "piano_c2", "piano_c4", "piano_c6", "upright_a4", "mbira_e3",
    "mbira_b4", "mbira_fs5", "kalimba_cs5", "kalimba_g5",
  ]
  assert_eq(standard.samples().length(), names.length())
  let root = @pitch.RootPitch(60.5)
  for i, name in names {
    assert_eq(standard.find(name[:]).unwrap().slot, i)
  }
  for name in ["", "2kick", "air.wav", "a b"] {
    let mut rejected = false
    ignore(standard.add_sample(name[:], root~)) catch {
      _ => rejected = true
    }
    assert_true(rejected)
  }
  let mut current = standard
  for i in names.length()..<@palette.SAMPLE_ENTRIES {
    let name = "voice_\{i}"
    let codes = Array::makei(name.length(), j => name[j].to_int())
    assert_true(
      buffer.stage(
        index=i - names.length(),
        name_codes=codes,
        root_midi=root.midi,
      )
      is Accepted,
    )
    codes.clear()
    let next = current.add_sample(name[:], root~)
    assert_true(next.extends_layout(current))
    assert_false(current.extends_layout(next))
    current = next
    assert_eq(current.find(name[:]).unwrap().slot, i)
    let mut dup_rejected = false
    ignore(current.add_sample(name[:], root~)) catch {
      @palette.SoundNameError::DuplicateName(_) => dup_rejected = true
      _ => ()
    }
    assert_true(dup_rejected)
    assert_true(standard.find(name[:]) is None)
  }
  let count = @palette.SAMPLE_ENTRIES - names.length()
  assert_true(buffer.commit(count~) is Accepted)
  assert_eq(buffer.snapshot().samples(), current.samples())
  for i in 0..<count {
    let name = "voice_\{i + names.length()}"
    let codes = Array::makei(name.length(), j => name[j].to_int())
    assert_true(
      buffer.stage(index=i, name_codes=codes, root_midi=root.midi) is Accepted,
    )
  }
  assert_true(
    buffer.stage(index=count, name_codes=[97], root_midi=root.midi) is BankFull,
  )
  assert_true(buffer.commit(count~) is BatchRejected)
  let mut full_rejected = false
  ignore(current.add_sample("overflow", root~)) catch {
    @palette.SoundNameError::BankFull(_) => full_rejected = true
    _ => ()
  }
  assert_true(full_rejected)
}

///|
test "CatalogBuffer::stage preserves fractional and endpoint roots and rejects invalid roots without mutating published catalog" {
  let buffer = @palette.CatalogBuffer()
  let codes = (name : String) => {
    Array::makei(name.length(), i => name[i].to_int())
  }
  assert_true(
    buffer.stage(index=0, name_codes=codes("low"), root_midi=0.0) is Accepted,
  )
  assert_true(
    buffer.stage(index=1, name_codes=codes("frac"), root_midi=60.25) is Accepted,
  )
  assert_true(
    buffer.stage(index=2, name_codes=codes("high"), root_midi=127.0) is Accepted,
  )
  assert_true(buffer.commit(count=3) is Accepted)

  let snap = buffer.snapshot()
  assert_eq(snap.find("low").unwrap().root.midi, 0.0)
  assert_eq(snap.find("frac").unwrap().root.midi, 60.25)
  assert_eq(snap.find("high").unwrap().root.midi, 127.0)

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
    assert_true(
      buffer.stage(index=0, name_codes=codes("low"), root_midi=0.0) is Accepted,
    )
    assert_true(
      buffer.stage(index=1, name_codes=codes("frac"), root_midi=60.25)
      is Accepted,
    )
    assert_true(
      buffer.stage(index=2, name_codes=codes("high"), root_midi=127.0)
      is Accepted,
    )
    assert_true(
      buffer.stage(index=3, name_codes=codes("bad"), root_midi=bad)
      is InvalidPitch,
    )
    assert_true(buffer.commit(count=4) is BatchRejected)
    assert_true(buffer.commit(count=3) is CountMismatch)
  }
  // Previously published entries remain intact.
  let after = buffer.snapshot()
  assert_eq(after.find("bad"), None)
  assert_eq(after.find("frac").unwrap().root.midi, 60.25)
}

///|
test "follow controls accept dense and sparse IDs up to 103 per instrument" {
  // Dense IDs >= 41 and sparse high IDs are valid ControlSpecs since Follower
  // indexes its 2-word mask by dense follow_slot rather than raw ID.
  let spec41 = @palette.ControlSpec(
    "level41",
    key=@control.LocalParam::follow(41).unwrap(),
    ownership=VoiceFollow,
    min=0.0,
    max=1.0,
    default=0.5,
  )
  assert_eq(spec41.name, "level41")
  let spec_sparse = @palette.ControlSpec(
    "level_sparse",
    key=@control.LocalParam::follow(500000).unwrap(),
    ownership=VoiceFollow,
    min=0.0,
    max=1.0,
    default=0.5,
  )
  assert_eq(spec_sparse.name, "level_sparse")

  // ControlTableBuilder enforces the 103-follow-control cap (25 built-ins + 103 = 128 bits).
  let builder = @palette.ControlTableBuilder()
  for i in 0..<103 {
    ignore(builder.add("f_\{i}", ownership=VoiceFollow))
  }
  let overflow : Result[@control.LocalParam, @palette.ControlSpecError] = Ok(
    builder.add("f_105", ownership=VoiceFollow),
  ) catch {
    error => Err(error)
  }
  assert_true(overflow is Err(TooManyFollowControls(103)))
}

///|
test "catalogs match by the root pitch of an instrument" {
  let add = (root : Double) => {
    @palette.Catalog::standard().add_instrument(
      "reed",
      root=@pitch.RootPitch(root),
    )
  }
  assert_eq(add(48.0).find("reed").unwrap().root.midi, 48.0)
  assert_true(add(48.0).extends_layout(add(48.0)))
  assert_false(add(48.0).extends_layout(add(60.0)))
}

///|
test "a catalog has an entry for each of its own sounds, of the right kind" {
  let catalog = @palette.Catalog::standard()
    .add_instrument("tick")
    .add_sample("rain", root=@pitch.RootPitch(53.0))
  for i, entry in catalog.samples() {
    assert_eq(entry.sound.slot, i)
    assert_eq(catalog.sample(entry.sound), Some(entry))
    assert_eq(catalog.instrument(entry.sound), None)
  }
  for entry in catalog.instruments() {
    assert_eq(catalog.instrument(entry.sound), Some(entry))
    assert_eq(catalog.sample(entry.sound), None)
  }
  for name in ["tick", "rain"] {
    let sound = catalog.find(name).unwrap()
    assert_true(catalog.contains(sound))
    assert_false(@palette.Catalog::standard().contains(sound))
  }
}

///|
test "a description is not part of a sound or of the layout" {
  let plain = @palette.Catalog::standard().add_instrument("tick")
  let described = @palette.Catalog::standard().add_instrument(
    "tick",
    description="a tick",
  )
  assert_eq(plain.find("tick"), described.find("tick"))
  assert_true(described.contains(plain.find("tick").unwrap()))
  assert_true(described.extends_layout(plain))
  assert_true(plain.extends_layout(described))
}

///|
fn stage_names(
  buffer : @palette.CatalogBuffer,
  names : Array[String],
) -> Array[@palette.LayoutStatus] {
  [
    for index, name in names => {
      buffer.stage(
        index~,
        name_codes=Array::makei(name.length(), i => name[i].to_int()),
        root_midi=60.0,
      )
    }
  ]
}

///|
test "a buffer appends after every sample its catalog already has" {
  let root = @pitch.RootPitch(53.0)
  let start = @palette.Catalog::standard()
    .add_instrument("tick")
    .add_sample("rain", root~)
  let buffer = @palette.CatalogBuffer(catalog=start)
  assert_true(buffer.snapshot().extends_layout(start))
  for taken in ["rain", "tick"] {
    assert_true(stage_names(buffer, [taken]) is [DuplicateName])
  }
  assert_true(stage_names(buffer, ["hail", "wind"]) is [Accepted, Accepted])
  assert_true(buffer.commit(count=2) is Accepted)
  let grown = buffer.snapshot()
  assert_true(grown.extends_layout(start))
  let slots = ["rain", "hail", "wind"].map(name => {
    grown.sample(grown.find(name).unwrap()).unwrap().sound.slot
  })
  assert_eq(slots, [11, 12, 13])
  // The catalog it started from is unchanged.
  assert_true(start.find("hail") is None)
}

///|
test "a buffer of a full catalog has no room and stays readable" {
  let root = @pitch.RootPitch(60.0)
  let mut full = @palette.Catalog::standard()
  for i in full.samples().length()..<@palette.SAMPLE_ENTRIES {
    full = full.add_sample("voice_\{i}", root~)
  }
  let buffer = @palette.CatalogBuffer(catalog=full)
  assert_true(stage_names(buffer, ["hail"]) is [BankFull])
  assert_true(buffer.commit(count=1) is BatchRejected)
  assert_true(buffer.snapshot().extends_layout(full))
}

///|
test "an added sound comes before a built-in one with its name" {
  let standard = @palette.Catalog::standard()
  let root = @pitch.RootPitch(50.0)
  for name in ["bd", "triangle", "piano_c4", "crash"] {
    let built_in = standard.find(name).unwrap()
    let buffer = @palette.CatalogBuffer()
    assert_true(stage_names(buffer, [name, name]) is [Accepted, DuplicateName])
    assert_true(stage_names(buffer, [name]) is [Accepted])
    assert_true(buffer.commit(count=1) is Accepted)
    for
      own in [
        standard.add_instrument(name),
        standard.add_sample(name, root~),
        buffer.snapshot(),
      ] {
      assert_true(own.extends_layout(standard))
      let added = own.find(name).unwrap()
      assert_true(added != built_in)
      assert_true(own.names(added))
      assert_false(own.names(built_in))
      // The slot of the built-in one stays, for what already plays it.
      assert_true(own.contains(built_in))
      let listed = own.sounds().filter(sound => sound.name() == name).collect()
      assert_eq(listed, [added])
      let mut refused = 0
      ignore(own.add_instrument(name)) catch {
        _ => refused += 1
      }
      ignore(own.add_sample(name, root~)) catch {
        _ => refused += 1
      }
      assert_eq(refused, 2)
    }
  }
}

///|
test "a sound that the text only uses as a part takes the built-in name" {
  let standard = @palette.Catalog::standard()
  let organ = standard.find("organ").unwrap()
  let catalog = standard.add_part("organ", input="x")
  assert_true(standard.names(organ))
  assert_false(catalog.names(organ))
  assert_false(catalog.sounds().any(sound => sound.name() == "organ"))
  assert_true(catalog.find("organ") is None)
}

///|
test "ControlTableBuilder accepts 64 and 65 onset controls without aborting" {
  for count in [64, 65] {
    let builder = @palette.ControlTableBuilder()
    for i in 0..<count {
      ignore(builder.add("c\{i}", ownership=VoiceOnset))
    }
    assert_eq(builder.finish().length(), count)
  }
}

///|
test "#803 phase 1: public API admission for sparse raw IDs vs dense ControlTableBuilder" {
  // Public `ControlSpec` + `Catalog::add_instrument` admit sparse raw IDs
  // directly: 40, 41, >DIRECT_PARAM_SLOT_CAP (600 -> local_slot 1201), and
  // MAX_PARAM_INDICES - 1.
  let sparse_ids = [40, 41, 600, @control.MAX_PARAM_INDICES - 1]
  let specs : Array[@palette.ControlSpec] = []
  for i, id in sparse_ids {
    specs.push(
      @palette.ControlSpec(
        "sp_\{i}",
        key=@control.LocalParam::follow(id).unwrap(),
        ownership=VoiceFollow,
        min=0.0,
        max=1.0,
        default=0.25,
      ),
    )
  }
  let catalog = @palette.Catalog::standard().add_instrument(
    "sparse_bank",
    controls=ReadOnlyArray::from_array(specs),
  )
  let sound = catalog.find("sparse_bank").unwrap()
  let entry = catalog.instrument(sound).unwrap()
  assert_eq(entry.controls.length(), 4)
  for i, id in sparse_ids {
    assert_eq(entry.controls[i].key, @control.LocalParam::follow(id).unwrap())
  }

  // `ControlTableBuilder` (used by `VoicePatch::instrument` / `InstrumentBuilder::follow`)
  // always assigns dense sequential IDs 0..102 and rejects the 104th with
  // `TooManyFollowControls(103)`.
  let builder = @palette.ControlTableBuilder()
  for i in 0..<103 {
    let key = builder.add("dense_\{i}", ownership=VoiceFollow)
    assert_eq(key, @control.LocalParam::follow(i).unwrap())
  }
  let finished = builder.finish()
  assert_eq(finished.length(), 103)
}

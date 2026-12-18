///|
#cfg(target="native")
fn factory_sources() -> Map[String, (Bytes, @sample_assets.ChannelPolicy)] {
  Map([ for name, bytes in @bank.files() => (name, (bytes, Mono)) ])
}

///|
#cfg(target="native")
async test "render reads every recording once, skipping generators even for an unused project sample" {
  let name = @sound.SampleName::parse("breath").unwrap()
  let root = @moondsp.RootPitch(69.0)
  let catalog = @sound.Catalog::standard().add(name~, root~).unwrap()
  let bank = factory_sources()
  let reads = []
  try
    render(
      "s(\"ping\")",
      key => {
        reads.push(key)
        bank.get(key)
      },
      catalog~,
      cycles=Cycles(1),
    )
  catch {
    MissingSample(sample) => assert_eq(sample.name(), "breath")
    error => raise error
  } noraise {
    _ => fail("missing project recording was ignored")
  }
  assert_eq(
    reads,
    [
      for s in catalog.samples() if s.source() is Recorded => s.name()
    ],
  )
}

///|
#cfg(target="native")
async test "stream only frames copied from the last block" {
  // A cycle ends at frame 24000 inside a block. Neither the next
  // downbeat nor the hit at 24047 belongs to the first cycle.
  let source = "bpm(480); s(\"bd*256\").fast(2)"
  let bank = factory_sources()
  let rows = []
  let mix = render(source, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
    rows.push(line)
  })
  assert_eq(mix.stats.onsets, 512)
  assert_eq(rows.length(), 512)
  // One more frame admits the downbeat, but not the following hit.
  let more = []
  let extended = render(
    source,
    name => bank.get(name),
    cycles=Cycles(1),
    ending=KeepPlaying(Frames(1)),
    on_onset_json=line => more.push(line),
  )
  assert_eq(extended.stats.onsets, 513)
  assert_eq(more.length(), 513)
  assert_eq(more[:512], rows[:])
  assert_true(more[512].contains("\"sample\":24000,"))
}

///|
#cfg(target="native")
async test "the mix, solos, sections and event stream share the same last onset" {
  // At 480 bpm the three parts start one frame before, exactly on and
  // one frame after the requested end, in the middle of a block.
  let source =
    #|let hit = s("bd");
    #|song(bpm(480), section("a", 1, hit),
    #|  part("before", "a", 23999/24000),
    #|  part("at", "a", 1),
    #|  part("after", "a", 24001/24000))
  let bank = factory_sources()
  for
    (ending, count, tail) in (
      [(LetRing(Frames(2)), 1, 2), (KeepPlaying(Frames(2)), 3, 0)] :
      Array[(@offline.Ending, Int32, Int32)]) {
    let rows = []
    let mix = render(
      source,
      name => bank.get(name),
      cycles=Cycles(1),
      ending~,
      layers=true,
      on_onset_json=line => rows.push(line),
    )
    assert_eq(mix.stats.frames, 24002)
    assert_eq(mix.tail_frames, tail)
    assert_eq(mix.stats.onsets, count)
    assert_eq(mix.layers[0].stats, mix.stats)
    assert_eq(mix.layers[0].sections.length(), count)
    assert_eq(mix.sections.length(), count)
    assert_eq(mix.sections[0].end, 24002 - tail)
    assert_eq(rows.length(), count)
    for i, line in rows {
      assert_true(line.contains("\"sample\":\{23999 + i},"))
    }
  }
}

///|
#cfg(target="native")
async test "the rounded downbeat carried from the last block cannot start a release" {
  // The next cycle begins at 94426.229... and dispatches on frame 94427.
  let source = "bpm(122); s(\"bd\")"
  let bank = factory_sources()
  let rows = []
  let ring = render(
    source,
    name => bank.get(name),
    cycles=Cycles(1),
    ending=LetRing(Cycles(1)),
    on_onset_json=line => rows.push(line),
  )
  assert_eq(ring.stats.frames, 188853)
  assert_eq(ring.tail_frames, 94426)
  assert_eq(rows.length(), 1)
  let more = []
  let next = render(
    source,
    name => bank.get(name),
    cycles=Cycles(1),
    ending=KeepPlaying(Cycles(1)),
    on_onset_json=line => more.push(line),
  )
  assert_eq(next.stats.frames, ring.stats.frames)
  assert_eq(more.length(), 2)
  assert_eq(rows[0], more[0])
  assert_true(more[1].contains("\"sample\":94427,"))
  assert_true(ring.samples[:188854] == next.samples[:188854])
  assert_true(ring.samples[188854:] != next.samples[188854:])
}

///|
#cfg(target="native")
async test "a rejected note fails rendering with or without an event stream" {
  let source = "song(section(\"a\",1,stack(s(\"bd\"),note(\"60\").lpf(30000))),part(\"one\",\"a\"))"
  let bank = factory_sources()
  for stream in [false, true] {
    try {
      if stream {
        render(source, name => bank.get(name), on_onset_json=_ => ())
      } else {
        render(source, name => bank.get(name))
      }
    } catch {
      RenderFailure::RejectedNotes(1) => ()
      error => raise error
    } noraise {
      _ => fail("exported a song with a missing note")
    }
  }
}

///|
#cfg(target="native")
async test "a writer error stops emission and propagates unchanged" {
  let source = "bpm(480); s(\"bd*4\")"
  let bank = factory_sources()
  let mut writes = 0
  try
    render(source, name => bank.get(name), cycles=Cycles(1), on_onset_json=_ => {
      writes += 1
      raise Failure::Failure("stop")
    })
  catch {
    Failure::Failure("stop") => ()
    error => raise error
  } noraise {
    _ => fail("expected write error")
  }
  assert_eq(writes, 1)
}

///|
#cfg(target="native")
async test "a nested render owns a separate player and observer" {
  let source = "bpm(480); s(\"bd*4\")"
  let bank = factory_sources()
  let cycles = Cycles(1)
  let expected = render(source, name => bank.get(name), cycles~)
  let mut lines = 0
  let actual = render(source, name => bank.get(name), cycles~, on_onset_json=_ => {
    if lines == 0 {
      let inner = []
      let nested = render(
        "bpm(480); s(\"hh*2\")",
        name => bank.get(name),
        cycles~,
        on_onset_json=line => inner.push(line),
      )
      assert_eq(nested.stats.onsets, 2)
      assert_eq(inner.length(), 2)
      assert_true(inner[0].contains("\"sound\":\"hh\""))
    }
    lines += 1
  })
  assert_eq(lines, 4)
  assert_eq(actual.stats.onsets, 4)
  assert_eq(actual.samples, expected.samples)
}

///|
#cfg(target="native")
async test "carried and fresh onsets share the next block without gaps" {
  // 24000 / 16384 frames per step. Step 87 (127.44140625) is carried
  // to frame 128, step 88 (128.90625) is queried in the second block.
  let source = "bpm(480); s(\"bd*256\").fast(64).gain(0)"
  let bank = factory_sources()
  let mut lines = 0
  let mix = render(source, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
    if lines == 87 || lines == 88 {
      let sample = if lines == 87 { 128 } else { 129 }
      assert_true(line.contains("\"seq\":\{lines},\"sample\":\{sample},"))
    }
    lines += 1
  })
  assert_eq(lines, 16384)
  assert_eq(mix.stats.onsets, lines)
}

///|
test "event export rejects non-finite pitches" {
  for pitch in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    try onset_line(1, 10, Note(@sound.Instrument::pluck(), pitch~)) catch {
      InvalidOnset(1) => ()
      error => raise error
    } noraise {
      _ => fail("expected invalid onset")
    }
  }
}

///|
#cfg(target="native")
async test "a full block keeps ties, checks order across drains and never emits a partial overflow" {
  let buffer = OnsetBlock()
  let n = buffer.frames.length()
  let rows = []
  for _ in 0..<n {
    buffer.record(10, Hit(Bd))
  }
  buffer.drain(n, line => rows.push(line))
  assert_eq(rows.length(), n)
  buffer.record(9, Hit(Bd))
  try buffer.drain(n + 1, line => rows.push(line)) catch {
    InvalidOnset(index) => assert_eq(index, n)
    error => raise error
  } noraise {
    _ => fail("expected invalid order")
  }
  let overflow = OnsetBlock()
  for _ in 0..<(n + 1) {
    overflow.record(11, Hit(Bd))
  }
  try overflow.drain(n + 1, line => rows.push(line)) catch {
    TooManyOnsets(limit) => assert_eq(limit, n)
    error => raise error
  } noraise {
    _ => fail("expected capacity error")
  }
  assert_eq(rows.length(), n)
}

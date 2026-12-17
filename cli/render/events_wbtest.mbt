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
      tail=Tail(0.0),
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
  // A cycle is 24000 frames. Its last block extends to 24064, so both
  // the next downbeat and the following hit at 24047 are processed.
  let source = "bpm(480); s(\"bd*256\").fast(2)"
  let bank = factory_sources()
  let rows = []
  let mix = render(
    source,
    name => bank.get(name),
    cycles=Cycles(1),
    tail=Tail(0.0),
    on_onset_json=line => rows.push(line),
  )
  assert_eq(mix.stats.onsets, 512)
  assert_eq(rows.length(), 512)
  // One more frame admits the downbeat, but not the following hit.
  let more = []
  let extended = render(
    source,
    name => bank.get(name),
    cycles=Cycles(1),
    tail=Tail(1.0 / 48000.0),
    on_onset_json=line => more.push(line),
  )
  assert_eq(extended.stats.onsets, 513)
  assert_eq(more.length(), 513)
  assert_eq(more[:512], rows[:])
  assert_true(more[512].contains("\"sample\":24000,"))
}

///|
#cfg(target="native")
async test "a rejected note fails rendering with or without an event stream" {
  let source = "song(section(\"a\",1,stack(s(\"bd\"),note(\"60\").lpf(30000))),part(\"one\",\"a\"))"
  let bank = factory_sources()
  for stream in [false, true] {
    let tail = Tail(0.0)
    try {
      if stream {
        render(source, name => bank.get(name), tail~, on_onset_json=_ => ())
      } else {
        render(source, name => bank.get(name), tail~)
      }
    } catch {
      RenderFailure::Recording(RejectedNotes(1)) => ()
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
    render(source, name => bank.get(name), cycles=Cycles(1), tail=Tail(0.0), on_onset_json=_ => {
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
  let tail = Tail(0.0)
  let expected = render(source, name => bank.get(name), cycles~, tail~)
  let mut lines = 0
  let actual = render(source, name => bank.get(name), cycles~, tail~, on_onset_json=_ => {
    if lines == 0 {
      let inner = []
      let nested = render(
        "bpm(480); s(\"hh*2\")",
        name => bank.get(name),
        cycles~,
        tail~,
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
  let mix = render(
    source,
    name => bank.get(name),
    cycles=Cycles(1),
    tail=Tail(0.0),
    on_onset_json=line => {
      if lines == 87 || lines == 88 {
        let sample = if lines == 87 { 128 } else { 129 }
        assert_true(line.contains("\"seq\":\{lines},\"sample\":\{sample},"))
      }
      lines += 1
    },
  )
  assert_eq(lines, 16384)
  assert_eq(mix.stats.onsets, lines)
}

///|
test "event export rejects non-finite pitches" {
  for pitch in [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0] {
    try onset_line(1, 10, Note(Pluck, pitch~)) catch {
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

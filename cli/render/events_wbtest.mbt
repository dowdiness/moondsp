///|
#cfg(target="native")
fn push_test_onset(
  block : OnsetBlock,
  frame : Int32,
  note : @sound.Note,
  playback~ : @player.OnsetPlayback = @player.OnsetPlayback::empty(),
) -> Unit {
  let i = block.used
  block.used += 1
  if i < block.frames.length() {
    block.frames[i] = frame
    block.sounds[i] = note.sound
    block.pitches[i] = note.pitch
    block.playbacks[i] = playback
  }
}

///|
#cfg(target="native")
fn empty_onset_block() -> OnsetBlock {
  let capacity = 2 * @mini.MAX_EVENTS_PER_QUERY
  {
    used: 0,
    previous: 0,
    frames: FixedArray::make(capacity, 0),
    sounds: FixedArray::make(capacity, @sound.default_sound),
    pitches: FixedArray::make(capacity, 0.0 / 0.0),
    playbacks: FixedArray::make(capacity, @player.OnsetPlayback::empty()),
    part_indices: FixedArray::make(capacity, -1),
    repetitions: FixedArray::make(capacity, 0L),
    layer_counts: FixedArray::make(capacity, 0),
    layer_serials: FixedArray::make(capacity * @player.MAX_BINDING_DEPTH, 0L),
    outline: [],
    definitions: Map([]),
  }
}

///|
#cfg(target="native")
fn factory_sources() -> Map[String, (Bytes, @sample_assets.ChannelPolicy)] {
  Map([ for name, bytes in @bank.files() => (name, (bytes, Mono)) ])
}

///|
#cfg(target="native")
async test "render reads every recording once, skipping generators even for an unused project sample" {
  let root = @moondsp.RootPitch(69.0)
  let catalog = @sound.Catalog::standard().add_sample("breath", root~)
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
    MissingSample(sample) => assert_eq(sample.sound.name(), "breath")
    error => raise error
  } noraise {
    _ => fail("missing project recording was ignored")
  }
  assert_eq(
    reads,
    [
      for s in catalog.samples() if s.waveform is Recorded => s.sound.name()
    ],
  )
}

///|
#cfg(target="native")
async test "a project sample with the name of a built-in recording is read once" {
  let root = @moondsp.RootPitch(60.0)
  let catalog = @sound.Catalog::standard().add_sample("piano_c4", root~)
  let bank = factory_sources()
  let reads = []
  let mix = render(
    "s(\"piano_c4\")",
    key => {
      reads.push(key)
      bank.get(key)
    },
    catalog~,
    cycles=Cycles(1),
  )
  assert_eq(reads.filter(key => key == "piano_c4").length(), 1)
  assert_eq(mix.stats.level.onsets, 1)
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
  assert_eq(mix.stats.level.onsets, 512)
  assert_eq(rows.length(), 512)
  // The second cycle starts with the downbeat.
  let more = []
  let extended = render(source, name => bank.get(name), cycles=Cycles(2), on_onset_json=line => {
    more.push(line)
  })
  assert_eq(extended.stats.level.onsets, 1024)
  assert_eq(more.length(), 1024)
  assert_eq(more[:512], rows[:])
  assert_true(more[512].contains("\"sample\":24000,"))
}

///|
#cfg(target="native")
async test "the mix, layers, sections and event stream share the same last onset" {
  // At 480 bpm the three parts start one frame before, exactly on and
  // one frame after the requested end, in the middle of a block.
  let source =
    #|let hit = s("bd");
    #|song(bpm(480), section("a", 1, hit),
    #|  part("before", "a", 23999/24000),
    #|  part("at", "a", 1),
    #|  part("after", "a", 24001/24000))
  let bank = factory_sources()
  for (cycles, count) in ([(Some(1), 1), (None, 3)] : Array[(Int32?, Int32)]) {
    let rows = []
    let mix = render(
      source,
      name => bank.get(name),
      cycles?=cycles.map(n => Cycles(n)),
      layers=true,
      on_onset_json=line => rows.push(line),
    )
    let body = mix.stats.level.frames
    assert_eq(body, if cycles is Some(_) { 24000 } else { 48001 })
    assert_eq(mix.stats.level.onsets, count)
    let (_, wholes) = rendered_with_wholes(source, cycles?)
    assert_level(wholes[0], mix.stats.level)
    assert_eq(mix.layers[0].sections.length(), count)
    assert_eq(mix.sections.length(), count)
    assert_eq(frames(mix, mix.sections[count - 1]).1, body)
    assert_eq(rows.length(), count)
    for i, line in rows {
      assert_true(line.contains("\"sample\":\{23999 + i},"))
    }
  }
}

///|
#cfg(target="native")
async test "the rounded downbeat carried from the last block cannot start the ring" {
  // The next cycle begins at 94426.229... and dispatches on frame 94427.
  let source = "bpm(122); s(\"bd\").room(0.6)"
  let bank = factory_sources()
  let rows = []
  let ring = render(source, name => bank.get(name), on_onset_json=line => {
    rows.push(line)
  })
  assert_eq(ring.stats.level.frames, 94427)
  assert_true(ring.tail_frames > 0)
  assert_eq(rows.length(), 1)
  let more = []
  let next = render(source, name => bank.get(name), cycles=Cycles(2), on_onset_json=line => {
    more.push(line)
  })
  assert_eq(more.length(), 2)
  assert_eq(rows[0], more[0])
  assert_true(more[1].contains("\"sample\":94427,"))
  assert_true(ring.samples[:188854] == next.samples[:188854])
  assert_true(
    ring.samples[188854:] != next.samples[188854:ring.samples.length()],
  )
}

///|
#cfg(target="native")
async test "a rejected note fails rendering with or without an event stream" {
  let source = "song(section(\"a\",1,stack(s(\"bd\"),note(\"60\").attack(80000))),part(\"one\",\"a\"))"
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
      assert_eq(nested.stats.level.onsets, 2)
      assert_eq(inner.length(), 2)
      assert_true(inner[0].contains("\"sound\":\"hh\""))
    }
    lines += 1
  })
  assert_eq(lines, 4)
  assert_eq(actual.stats.level.onsets, 4)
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
  assert_eq(mix.stats.level.onsets, lines)
}

///|
test "onset_line serializes lean row with null fields for empty playback" {
  let line = onset_line(
    0,
    0,
    @sound.Note(@sound.kick),
    Pattern,
    [],
    @player.OnsetPlayback::empty(),
  )
  guard @json.parse(line)
    is {
      "seq": Number(0.0, ..),
      "sample": Number(0.0, ..),
      "seconds": Number(0.0, ..),
      "kind": String("note"),
      "sound": String("bd"),
      "pitch": Number(60.0, ..),
      "note": String("C4"),
      "part": Null,
      "layers": Array([]),
      "playback": {
        "duration_samples": Number(0.0, ..),
        "duration_seconds": Number(0.0, ..),
        "gain": Null,
        "pan": Null,
        "slice": Null,
        ..
      },
      ..
    } else {
    fail("unexpected onset line: \{line}")
  }
  assert_false(line.contains("\"type\""))
  assert_false(line.contains("\"sample_rate\""))
}

///|
test "midi_note_name formats integer MIDI pitches and returns null otherwise" {
  assert_eq(midi_note_name(60.0), Json::string("C4"))
  assert_eq(midi_note_name(69.0), Json::string("A4"))
  assert_eq(midi_note_name(61.0), Json::string("C#4"))
  assert_eq(midi_note_name(0.0), Json::string("C-1"))
  assert_eq(midi_note_name(60.5), Json::null())
  assert_eq(midi_note_name(0.0 / 0.0), Json::null())
}

///|
test "event export rejects infinite pitches" {
  for pitch in [1.0 / 0.0, -1.0 / 0.0] {
    try
      onset_line(
        1,
        10,
        Note(@sound.pluck, pitch~),
        Pattern,
        [],
        @player.OnsetPlayback::empty(),
      )
    catch {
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
  let buffer = empty_onset_block()
  let n = buffer.frames.length()
  let rows = []
  for _ in 0..<n {
    push_test_onset(buffer, 10, @sound.Note(@sound.kick))
  }
  buffer.drain(n, line => rows.push(line))
  assert_eq(rows.length(), n)
  push_test_onset(buffer, 9, @sound.Note(@sound.kick))
  try buffer.drain(n + 1, line => rows.push(line)) catch {
    InvalidOnset(index) => assert_eq(index, n)
    error => raise error
  } noraise {
    _ => fail("expected invalid order")
  }
  let overflow = empty_onset_block()
  for _ in 0..<(n + 1) {
    push_test_onset(overflow, 11, @sound.Note(@sound.kick))
  }
  try overflow.drain(n + 1, line => rows.push(line)) catch {
    TooManyOnsets(limit) => assert_eq(limit, n)
    error => raise error
  } noraise {
    _ => fail("expected capacity error")
  }
  assert_eq(rows.length(), n)
}

///|
#cfg(target="native")
async test "onset events distinguishes slice bounds while leaving WAV unchanged" {
  let forward =
    #|bpm(112);
    #|s("piano_c4").slice(16, "0 ~ 3 ~ [6 7] ~ 4 11 ~ 9 2 ~ 14 ~ 7 15")
  let reversed =
    #|bpm(112);
    #|s("piano_c4").slice(16, "15 ~ 12 ~ [9 8] ~ 11 4 ~ 6 13 ~ 1 ~ 8 0")
  let bank = factory_sources()
  let disabled = render(forward, name => bank.get(name), cycles=Cycles(1))
  let fwd_rows = []
  let fwd_mix = render(forward, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
    fwd_rows.push(line)
  })
  let rev_rows = []
  ignore(
    render(reversed, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
      rev_rows.push(line)
    }),
  )
  assert_eq(disabled.samples, fwd_mix.samples)
  assert_eq(disabled.stats.level.onsets, fwd_rows.length())
  assert_eq(fwd_rows.length(), rev_rows.length())
  guard @json.parse(fwd_rows[0])
    is {
      "kind": String("play"),
      "sound": String("piano_c4"),
      "playback": {
        "slice": {
          "start": Number(fwd_start, ..),
          "end": Number(fwd_end, ..),
          "rate": Number(fwd_rate, ..),
          ..
        },
        ..
      },
      ..
    } else {
    fail("unexpected forward row: \{fwd_rows[0]}")
  }
  guard @json.parse(rev_rows[0])
    is {
      "playback": {
        "slice": {
          "start": Number(rev_start, ..),
          "end": Number(rev_end, ..),
          "rate": Number(rev_rate, ..),
          ..
        },
        ..
      },
      ..
    } else {
    fail("unexpected reversed row: \{rev_rows[0]}")
  }
  assert_eq(fwd_start, 0.0)
  assert_eq(fwd_end, 1.0 / 16.0)
  assert_eq(fwd_rate, 1.0)
  assert_eq(rev_start, 15.0 / 16.0)
  assert_eq(rev_end, 1.0)
  assert_eq(rev_rate, 1.0)
}

///|
#cfg(target="native")
async test "onset events reports signed playback rate with speed, reverse, and pitch transposition" {
  let bank = factory_sources()
  let cases : Array[(String, Double)] = [
    ("bpm(120); s(\"piano_c4\").speed(2)", 2.0),
    ("bpm(120); s(\"piano_c4\").speed(-1)", -1.0),
    ("bpm(120); note(\"c5\").s(\"piano_c4\")", 2.0),
    ("bpm(120); note(\"c5\").s(\"piano_c4\").speed(-0.5)", -1.0),
  ]
  for item in cases {
    let (source, expected_rate) = item
    let rows = []
    ignore(
      render(source, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
        rows.push(line)
      }),
    )
    assert_eq(rows.length(), 1)
    guard @json.parse(rows[0])
      is { "playback": { "slice": { "rate": Number(rate, ..), .. }, .. }, .. } else {
      fail("unexpected row for \{source}: \{rows[0]}")
    }
    assert_true((rate - expected_rate).abs() < 1.0e-9)
  }
}

///|
#cfg(target="native")
async test "onset events distinguishes gate duration, gain, pan, simultaneous notes, and cutoff" {
  let bank = factory_sources()
  let short_rows = []
  ignore(
    render(
      "bpm(120); note(\"c4\").s(\"triangle\").gate(0.25)",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => short_rows.push(line),
    ),
  )
  let long_rows = []
  ignore(
    render(
      "bpm(120); note(\"c4\").s(\"triangle\").gate(0.75)",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => long_rows.push(line),
    ),
  )
  guard @json.parse(short_rows[0])
    is {
      "sample": Number(0.0, ..),
      "kind": String("note"),
      "playback": {
        "duration_samples": Number(short_dur, ..),
        "gain": Number(default_gain, ..),
        "pan": Number(default_pan, ..),
        "slice": Null,
        ..
      },
      ..
    } else {
    fail("unexpected short row: \{short_rows[0]}")
  }
  guard @json.parse(long_rows[0])
    is {
      "sample": Number(0.0, ..),
      "playback": { "duration_samples": Number(long_dur, ..), .. },
      ..
    } else {
    fail("unexpected long row: \{long_rows[0]}")
  }
  assert_eq(short_dur, 24000.0)
  assert_eq(long_dur, 72000.0)
  assert_eq(default_gain, 1.0)
  assert_eq(default_pan, 0.0)
  let stack_rows = []
  ignore(
    render(
      "bpm(120); stack(note(\"c4\").s(\"triangle\").gain(0).pan(-0.75), note(\"e4\").s(\"triangle\").gain(0.4).pan(0.5))",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => stack_rows.push(line),
    ),
  )
  assert_eq(stack_rows.length(), 2)
  guard @json.parse(stack_rows[0])
    is {
      "seq": Number(0.0, ..),
      "sample": Number(0.0, ..),
      "playback": { "gain": Number(g0, ..), "pan": Number(p0, ..), .. },
      ..
    } else {
    fail("unexpected stack row 0: \{stack_rows[0]}")
  }
  guard @json.parse(stack_rows[1])
    is {
      "seq": Number(1.0, ..),
      "sample": Number(0.0, ..),
      "playback": { "gain": Number(g1, ..), "pan": Number(p1, ..), .. },
      ..
    } else {
    fail("unexpected stack row 1: \{stack_rows[1]}")
  }
  assert_eq(g0, 0.0)
  assert_true((p0 - -0.75).abs() < 1.0e-9)
  assert_eq(g1, 0.4)
  assert_eq(p1, 0.5)
  let cutoff_rows = []
  ignore(
    render(
      "bpm(120); note(\"~ c4\").s(\"triangle\").hold(2)",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => cutoff_rows.push(line),
    ),
  )
  assert_eq(cutoff_rows.length(), 1)
  guard @json.parse(cutoff_rows[0])
    is {
      "sample": Number(48000.0, ..),
      "playback": { "duration_samples": Number(cutoff_dur, ..), .. },
      ..
    } else {
    fail("unexpected cutoff row: \{cutoff_rows[0]}")
  }
  assert_eq(cutoff_dur, 96096.0)
}

///|
#cfg(target="native")
async test "onset block serializes absent playback fields as null" {
  let block = empty_onset_block()
  let rows = []
  push_test_onset(block, 0, @sound.Note(@sound.kick))
  block.drain(1, line => rows.push(line))
  guard @json.parse(rows[0])
    is {
      "kind": String("note"),
      "pitch": Number(60.0, ..),
      "playback": {
        "duration_samples": Number(0.0, ..),
        "gain": Null,
        "pan": Null,
        "slice": Null,
        ..
      },
      ..
    } else {
    fail("unexpected absent-detail row: \{rows[0]}")
  }
}

///|
#cfg(target="native")
async test "onset events reflects loopAt tempo fitting and hold duration" {
  let bank = factory_sources()
  let plain_rows = []
  ignore(
    render(
      "bpm(120); s(\"piano_c4\")",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => plain_rows.push(line),
    ),
  )
  let fit_rows = []
  ignore(
    render(
      "bpm(120); s(\"piano_c4\").loopAt(1)",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => fit_rows.push(line),
    ),
  )
  guard @json.parse(plain_rows[0])
    is {
      "playback": { "slice": { "rate": Number(plain_rate, ..), .. }, .. },
      ..
    } else {
    fail("unexpected plain row: \{plain_rows[0]}")
  }
  guard @json.parse(fit_rows[0])
    is { "playback": { "slice": { "rate": Number(fit_rate, ..), .. }, .. }, .. } else {
    fail("unexpected loopAt row: \{fit_rows[0]}")
  }
  assert_eq(plain_rate, 1.0)
  assert_true(fit_rate > 0.0 && fit_rate != 1.0)
  let hold_rows = []
  ignore(
    render(
      "bpm(120); note(\"c4\").s(\"triangle\").hold(0.1)",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => hold_rows.push(line),
    ),
  )
  guard @json.parse(hold_rows[0])
    is { "playback": { "duration_samples": Number(hold_dur, ..), .. }, .. } else {
    fail("unexpected hold row: \{hold_rows[0]}")
  }
  assert_eq(hold_dur, 4896.0)
}

///|
#cfg(target="native")
async test "onset events separates two layers sharing the same sound and pitch without changing WAV" {
  let source =
    #|bpm(120);
    #|let a = note("c4").s("triangle");
    #|let b = note("c4").s("triangle");
    #|stack(a, b)
  let bank = factory_sources()
  let plain = render(source, name => bank.get(name), cycles=Cycles(1))
  let rows = []
  let traced = render(source, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
    rows.push(line)
  })
  assert_eq(traced.samples, plain.samples)
  assert_eq(traced.stats.level.onsets, plain.stats.level.onsets)
  assert_eq(rows.length(), 2)
  guard @json.parse(rows[0])
    is {
      "sample": Number(0.0, ..),
      "seconds": Number(0.0, ..),
      "sound": String("triangle"),
      "pitch": Number(60.0, ..),
      "note": String("C4"),
      "part": Null,
      "layers": Array([String("a")]),
      ..
    } else {
    fail("unexpected layer a row: \{rows[0]}")
  }
  guard @json.parse(rows[1])
    is {
      "sample": Number(0.0, ..),
      "sound": String("triangle"),
      "pitch": Number(60.0, ..),
      "note": String("C4"),
      "part": Null,
      "layers": Array([String("b")]),
      ..
    } else {
    fail("unexpected layer b row: \{rows[1]}")
  }
}

///|
#cfg(target="native")
async test "onset events traces nested lets outer-to-inner and unnamed inline events as empty array" {
  let source =
    #|bpm(120);
    #|let motif = note("e4").s("triangle");
    #|let lead = motif.fast(2);
    #|stack(lead, s("bd"))
  let bank = factory_sources()
  let rows = []
  ignore(
    render(source, name => bank.get(name), cycles=Cycles(1), on_onset_json=line => {
      rows.push(line)
    }),
  )
  assert_eq(rows.length(), 3)
  let mut lead_count = 0
  let mut unnamed_count = 0
  for line in rows {
    match @json.parse(line) {
      {
        "kind": String("note"),
        "note": String("E4"),
        "layers": Array([String("lead"), String("motif")]),
        "part": Null,
        ..
      } => lead_count += 1
      {
        "kind": String("note"),
        "sound": String("bd"),
        "pitch": Number(60.0, ..),
        "note": String("C4"),
        "layers": Array([]),
        "part": Null,
        ..
      } => unnamed_count += 1
      _ => fail("unexpected nested/unnamed row: \{line}")
    }
  }
  assert_eq(lead_count, 2)
  assert_eq(unnamed_count, 1)
}

///|
#cfg(target="native")
async test "onset events reports part metadata, 1-based repetition, and local section_cycle for repeated parts" {
  let source =
    #|let bass = note("c3").s("triangle");
    #|song(bpm(120), section("verse", 1, bass), part("v", "verse")).repeat()
  let bank = factory_sources()
  let rows = []
  let mix = render(source, name => bank.get(name), cycles=Cycles(2), on_onset_json=line => {
    rows.push(line)
  })
  assert_eq(mix.stats.level.onsets, 2)
  assert_eq(rows.length(), 2)
  guard @json.parse(rows[0])
    is {
      "sample": Number(0.0, ..),
      "seconds": Number(0.0, ..),
      "note": String("C3"),
      "part": {
        "id": String(id0),
        "name": String("v"),
        "section": String("verse"),
        "repetition": Number(1.0, ..),
        ..
      },
      "layers": Array([String("bass")]),
      ..
    } else {
    fail("unexpected rep 1 row: \{rows[0]}")
  }
  guard @json.parse(rows[1])
    is {
      "sample": Number(96000.0, ..),
      "seconds": Number(2.0, ..),
      "note": String("C3"),
      "part": {
        "id": String(id1),
        "name": String("v"),
        "section": String("verse"),
        "repetition": Number(2.0, ..),
        ..
      },
      "layers": Array([String("bass")]),
      ..
    } else {
    fail("unexpected rep 2 row: \{rows[1]}")
  }
  assert_eq(id0, id1)
}

///|
#cfg(target="native")
async test "onset events and section stats distinguish overlapping song parts" {
  let source =
    #|let a = note("c4").s("triangle");
    #|let b = note("g4").s("triangle");
    #|song(
    #|  bpm(120),
    #|  section("s1", 2, a),
    #|  section("s2", 1, b),
    #|  part("intro", "s1", 0),
    #|  part("bridge", "s2", 1/2)
    #|)
  let bank = factory_sources()
  let rows = []
  let mix = render(source, name => bank.get(name), on_onset_json=line => {
    rows.push(line)
  })
  assert_eq(rows.length(), 3)
  assert_eq(mix.sections.length(), 2)
  assert_eq(mix.sections[0].part, "intro")
  assert_eq(mix.sections[0].name, "s1")
  // A part counts every note that starts during it, as its level does.
  assert_eq(mix.sections[0].stats.level.onsets, 3)
  assert_eq(mix.sections[1].part, "bridge")
  assert_eq(mix.sections[1].name, "s2")
  assert_eq(mix.sections[1].stats.level.onsets, 2)
  guard @json.parse(rows[0])
    is {
      "sample": Number(0.0, ..),
      "part": {
        "name": String("intro"),
        "section": String("s1"),
        "repetition": Number(1.0, ..),
        ..
      },
      "layers": Array([String("a")]),
      ..
    } else {
    fail("unexpected overlap row 0: \{rows[0]}")
  }
  guard @json.parse(rows[1])
    is {
      "sample": Number(48000.0, ..),
      "seconds": Number(1.0, ..),
      "part": {
        "name": String("bridge"),
        "section": String("s2"),
        "repetition": Number(1.0, ..),
        ..
      },
      "layers": Array([String("b")]),
      ..
    } else {
    fail("unexpected overlap row 1: \{rows[1]}")
  }
  guard @json.parse(rows[2])
    is {
      "sample": Number(96000.0, ..),
      "seconds": Number(2.0, ..),
      "part": {
        "name": String("intro"),
        "section": String("s1"),
        "repetition": Number(1.0, ..),
        ..
      },
      "layers": Array([String("a")]),
      ..
    } else {
    fail("unexpected overlap row 2: \{rows[2]}")
  }
}

///|
#cfg(target="native")
async test "onset events emits null note for microtonal pitches" {
  let bank = factory_sources()
  let rows = []
  ignore(
    render(
      "bpm(120); note(\"60.5\").s(\"triangle\")",
      name => bank.get(name),
      cycles=Cycles(1),
      on_onset_json=line => rows.push(line),
    ),
  )
  assert_eq(rows.length(), 1)
  guard @json.parse(rows[0]) is { "pitch": Number(60.5, ..), "note": Null, .. } else {
    fail("unexpected microtonal row: \{rows[0]}")
  }
}

///|
test "resolve_part and resolve_layers reject out-of-range metadata instead of falling back" {
  try resolve_part(3, [], 0, 1L) catch {
    InvalidOnset(3) => ()
    error => raise error
  } noraise {
    _ => fail("expected InvalidOnset for out-of-range part_index")
  }
  try resolve_part(4, [], -1, 1L) catch {
    InvalidOnset(4) => ()
    error => raise error
  } noraise {
    _ => fail("expected InvalidOnset for pattern with non-zero repetition")
  }
  try resolve_layers(5, Map([]), [99L][:]) catch {
    InvalidOnset(5) => ()
    error => raise error
  } noraise {
    _ => fail("expected InvalidOnset for unknown definition serial")
  }
}

///|
#cfg(target="native")
async test "onset events distinguishes part_id entries that share the same display name and section" {
  let source =
    #|let hit = note("c4").s("triangle");
    #|song(
    #|  bpm(120),
    #|  section("a", 1, hit),
    #|  part_id("left", "shared", "a", 0),
    #|  part_id("right", "shared", "a", 0)
    #|)
  let bank = factory_sources()
  let rows = []
  let mix = render(source, name => bank.get(name), on_onset_json=line => {
    rows.push(line)
  })
  assert_eq(rows.length(), 2)
  assert_eq(mix.sections.length(), 2)
  assert_eq(mix.sections[0].stats.level.onsets, 2)
  assert_eq(mix.sections[1].stats.level.onsets, 2)
  guard @json.parse(rows[0])
    is {
      "part": {
        "id": String("left"),
        "name": String("shared"),
        "section": String("a"),
        "repetition": Number(1.0, ..),
        ..
      },
      "layers": Array([String("hit")]),
      ..
    } else {
    fail("unexpected left part_id row: \{rows[0]}")
  }
  guard @json.parse(rows[1])
    is {
      "part": {
        "id": String("right"),
        "name": String("shared"),
        "section": String("a"),
        "repetition": Number(1.0, ..),
        ..
      },
      "layers": Array([String("hit")]),
      ..
    } else {
    fail("unexpected right part_id row: \{rows[1]}")
  }
}

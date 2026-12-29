///|
fn push_test_onset(
  log : OnsetLog,
  frame : Int32,
  note : @sound.Note,
  playback~ : @player.OnsetPlayback = @player.OnsetPlayback::empty(),
) -> Unit {
  let i = log.used
  log.used += 1
  if i < log.frames.length() {
    log.frames[i] = frame
    log.sounds[i] = note.sound
    log.pitches[i] = note.pitch
    log.playbacks[i] = playback
  }
}

///|
fn empty_log() -> OnsetLog raise {
  OnsetLog(accepted("silence()").cue.score().info, from=0, until=RATE)
}

///|
fn OnsetLog::lines(self : OnsetLog) -> Array[String] {
  lines_of(self.rows.to_string())
}

///|
fn lines_of(onsets : String) -> Array[String] {
  [
    for line in onsets.split("\n") if line != "" => line.to_owned()
  ]
}

///|
/// The note log of a score played once.
fn rows_of(text : String) -> Array[String] raise {
  lines_of(rendered(text, log=true).whole.onsets)
}

///|
#cfg(target="native")
fn factory_sources() -> Map[String, (Bytes, @sample_assets.ChannelPolicy)] {
  Map([ for name, bytes in @bank.files() => (name, (bytes, Mono)) ])
}

///|
#cfg(target="native")
async fn played(
  text : String,
  read : async (String) -> (Bytes, @sample_assets.ChannelPolicy)?,
  samples~ : ArrayView[@sample_assets.Entry] = [],
) -> Rendering {
  let job = Job(accepted(text, samples~))
  ignore(job.load(read))
  job.play()
}

///|
#cfg(target="native")
fn project_sample(name : String) -> @sample_assets.Entry {
  let file = @sample_assets.FileName::parse("\{name}.flac").unwrap()
  { name, file, root: "C4", channels: Mono, }
}

///|
#cfg(target="native")
async test "a render reads the recordings that the score plays, once, and names a missing one" {
  let bank = factory_sources()
  let samples = [project_sample("breath"), project_sample("piano_c4")]
  for
    case in [
      ("s(\"ping\")", []),
      ("s(\"piano_c4 mbira_b4 piano_c4 bd\")", ["mbira_b4", "piano_c4"]),
      ("s(\"breath\")", ["breath"]),
    ] {
    let (text, expected) = case
    let reads = []
    try
      played(
        text,
        key => {
          reads.push(key)
          bank.get(key)
        },
        samples~,
      )
    catch {
      MissingSample(sample) => assert_eq(sample.sound.name(), "breath")
      error => raise error
    } noraise {
      _ => assert_false(expected.contains("breath"))
    }
    reads.sort()
    assert_eq(reads, expected)
  }
}

///|
test "only notes that start before the score ends are played or logged" {
  // A cycle ends at frame 24000, inside a block. Neither the next downbeat nor
  // the hit at 24047 belongs to it.
  let once = rendered("bpm(480); s(\"bd*256\").fast(2)", log=true)
  assert_eq(once.stats.level.onsets, 512)
  let rows = lines_of(once.whole.onsets)
  assert_eq(rows.length(), 512)
  let twice = rows_of(
    "song(bpm(480), section(\"a\", 2, s(\"bd*256\").fast(2)), part(\"p\", \"a\"))",
  )
  assert_eq(twice.length(), 1024)
  assert_true(twice[511].contains(",\"sample\":23954,"))
  assert_true(rows[511].contains(",\"sample\":23954,"))
  assert_true(twice[512].contains(",\"sample\":24000,"))
}

///|
test "the mix, layers, sections and note log share the same last onset" {
  // At 480 bpm the parts start in the middle of a block, a frame apart. The
  // last one, a frame long, ends after them.
  let source =
    #|let hit = s("bd");
    #|song(bpm(480), section("a", 1/24000, hit),
    #|  part("before", "a", 23999/24000),
    #|  part("at", "a", 1),
    #|  part("after", "a", 24001/24000))
  let mix = rendered(source, log=true)
  let rows = lines_of(mix.whole.onsets)
  assert_eq(mix.stats.level.frames, 24002)
  assert_eq(mix.stats.level.onsets, 3)
  let (_, wholes) = rendered_with_wholes(source)
  assert_level(wholes[0], mix.stats.level)
  assert_eq(mix.layers[0].sections.length(), 3)
  assert_eq(mix.sections.length(), 3)
  assert_eq(frames(mix, mix.sections[2]).1, 24002)
  assert_eq(rows.length(), 3)
  for i, line in rows {
    assert_true(line.contains("\"sample\":\{23999 + i},"))
  }
}

///|
test "the rounded downbeat carried from the last block cannot start the ring" {
  // The next cycle begins at 94426.229... and dispatches on frame 94427.
  let ring = rendered("bpm(122); s(\"bd\").room(0.6)", log=true)
  assert_eq(ring.stats.level.frames, 94427)
  assert_true(ring.tail_frames > 0)
  assert_eq(lines_of(ring.whole.onsets).length(), 1)
  let on = rendered(
    "song(bpm(122), section(\"a\", 2, s(\"bd\").room(0.6)), part(\"p\", \"a\"))",
    log=true,
  )
  let more = lines_of(on.whole.onsets)
  assert_eq(more.length(), 2)
  assert_true(more[1].contains("\"sample\":94427,"))
  let body = 94427 * 2
  let end = ring.whole.samples.length()
  assert_true(ring.whole.samples[:body] == on.whole.samples[:body])
  assert_true(ring.whole.samples[body:] != on.whole.samples[body:end])
}

///|
/// Two gains, each of which a score may have. Their product is too large for a
/// number, so no voice takes the note.
fn too_loud() -> String {
  let huge = "1".pad_end(201, '0')
  "gain(\{huge}).gain(\{huge})"
}

///|
test "a rejected note fails the performance, with or without a log" {
  let source = "song(section(\"a\",1,stack(s(\"bd\"),note(\"60\").\{too_loud()})),part(\"one\",\"a\"))"
  for log in [false, true] {
    try rendered(source, log~) catch {
      RenderFailure::RejectedNotes(1) => ()
      error => raise error
    } noraise {
      _ => fail("exported a song with a missing note")
    }
  }
}

///|
test "carried and fresh onsets share the next block without gaps" {
  // 24000 / 16384 frames per step. Step 87 (127.44140625) is carried
  // to frame 128, step 88 (128.90625) is queried in the second block.
  let rows = rows_of("bpm(480); s(\"bd*256\").fast(64).gain(0)")
  assert_eq(rows.length(), 16384)
  assert_true(rows[87].contains("\"seq\":87,\"sample\":128,"))
  assert_true(rows[88].contains("\"seq\":88,\"sample\":129,"))
}

///|
test "onset_line serializes lean row with null fields for empty playback" {
  let line = onset_line(
    0,
    0,
    @sound.Note(@sound.kick),
    Json::null(),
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
        Json::null(),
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
test "a full block keeps ties, checks order across blocks and never writes a partial overflow" {
  let log = empty_log()
  let n = log.frames.length()
  for _ in 0..<n {
    push_test_onset(log, 10, @sound.Note(@sound.kick))
  }
  log.end_block()
  assert_eq(log.lines().length(), n)
  push_test_onset(log, 9, @sound.Note(@sound.kick))
  try log.end_block() catch {
    InvalidOnset(index) => assert_eq(index, n)
    error => raise error
  } noraise {
    _ => fail("expected invalid order")
  }
  let overflow = empty_log()
  for _ in 0..<(n + 1) {
    push_test_onset(overflow, 11, @sound.Note(@sound.kick))
  }
  try overflow.end_block() catch {
    TooManyOnsets(limit) => assert_eq(limit, n)
    error => raise error
  } noraise {
    _ => fail("expected capacity error")
  }
  assert_true(overflow.lines().is_empty())
}

///|
test "onset events distinguishes slice bounds while leaving WAV unchanged" {
  let forward =
    #|bpm(112);
    #|s("piano_c4").slice(16, "0 ~ 3 ~ [6 7] ~ 4 11 ~ 9 2 ~ 14 ~ 7 15")
  let reversed =
    #|bpm(112);
    #|s("piano_c4").slice(16, "15 ~ 12 ~ [9 8] ~ 11 4 ~ 6 13 ~ 1 ~ 8 0")
  let disabled = rendered(forward)
  let fwd_mix = rendered(forward, log=true)
  let fwd_rows = lines_of(fwd_mix.whole.onsets)
  let rev_rows = rows_of(reversed)
  assert_eq(disabled.whole.samples, fwd_mix.whole.samples)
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
test "onset events reports signed playback rate with speed, reverse, and pitch transposition" {
  let cases : Array[(String, Double)] = [
    ("bpm(120); s(\"piano_c4\").speed(2)", 2.0),
    ("bpm(120); s(\"piano_c4\").speed(-1)", -1.0),
    ("bpm(120); note(\"c5\").s(\"piano_c4\")", 2.0),
    ("bpm(120); note(\"c5\").s(\"piano_c4\").speed(-0.5)", -1.0),
  ]
  for item in cases {
    let (source, expected_rate) = item
    let rows = rows_of(source)
    assert_eq(rows.length(), 1)
    guard @json.parse(rows[0])
      is { "playback": { "slice": { "rate": Number(rate, ..), .. }, .. }, .. } else {
      fail("unexpected row for \{source}: \{rows[0]}")
    }
    assert_true((rate - expected_rate).abs() < 1.0e-9)
  }
}

///|
test "onset events distinguishes gate duration, gain, pan, simultaneous notes, and cutoff" {
  let short_rows = rows_of("bpm(120); note(\"c4\").s(\"triangle\").gate(0.25)")
  let long_rows = rows_of("bpm(120); note(\"c4\").s(\"triangle\").gate(0.75)")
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
  let stack_rows = rows_of(
    "bpm(120); stack(note(\"c4\").s(\"triangle\").gain(0).pan(-0.75), note(\"e4\").s(\"triangle\").gain(0.4).pan(0.5))",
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
  let cutoff_rows = rows_of("bpm(120); note(\"~ c4\").s(\"triangle\").hold(2)")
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
test "onset block serializes absent playback fields as null" {
  let log = empty_log()
  push_test_onset(log, 0, @sound.Note(@sound.kick))
  log.end_block()
  let rows = log.lines()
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
test "onset events reflects loopAt tempo fitting and hold duration" {
  let plain_rows = rows_of("bpm(120); s(\"piano_c4\")")
  let fit_rows = rows_of("bpm(120); s(\"piano_c4\").loopAt(1)")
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
  let hold_rows = rows_of("bpm(120); note(\"c4\").s(\"triangle\").hold(0.1)")
  guard @json.parse(hold_rows[0])
    is { "playback": { "duration_samples": Number(hold_dur, ..), .. }, .. } else {
    fail("unexpected hold row: \{hold_rows[0]}")
  }
  assert_eq(hold_dur, 4896.0)
}

///|
test "onset events separates two layers sharing the same sound and pitch without changing WAV" {
  let source =
    #|bpm(120);
    #|let a = note("c4").s("triangle");
    #|let b = note("c4").s("triangle");
    #|stack(a, b)
  let plain = rendered(source)
  let traced = rendered(source, log=true)
  let rows = lines_of(traced.whole.onsets)
  assert_eq(traced.whole.samples, plain.whole.samples)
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
test "onset events traces nested lets outer-to-inner and unnamed inline events as empty array" {
  let source =
    #|bpm(120);
    #|let motif = note("e4").s("triangle");
    #|let lead = motif.fast(2);
    #|stack(lead, s("bd"))
  let rows = rows_of(source)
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
test "a note of a repeating song names its part, which is played once" {
  let source =
    #|let bass = note("c3").s("triangle");
    #|song(bpm(120), section("verse", 1, bass), part("v", "verse")).repeat()
  let mix = rendered(source, log=true)
  assert_eq(mix.stats.level.onsets, 1)
  guard lines_of(mix.whole.onsets) is [line] else { fail("one note") }
  guard @json.parse(line)
    is {
      "sample": Number(0.0, ..),
      "note": String("C3"),
      "part": {
        "id": String(_),
        "name": String("v"),
        "section": String("verse"),
        ..
      },
      "layers": Array([String("bass")]),
      ..
    } else {
    fail("unexpected row: \{line}")
  }
}

///|
test "onset events and section stats distinguish overlapping song parts" {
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
  let mix = rendered(source, log=true)
  let rows = lines_of(mix.whole.onsets)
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
      "part": { "name": String("intro"), "section": String("s1"), .. },
      "layers": Array([String("a")]),
      ..
    } else {
    fail("unexpected overlap row 0: \{rows[0]}")
  }
  guard @json.parse(rows[1])
    is {
      "sample": Number(48000.0, ..),
      "seconds": Number(1.0, ..),
      "part": { "name": String("bridge"), "section": String("s2"), .. },
      "layers": Array([String("b")]),
      ..
    } else {
    fail("unexpected overlap row 1: \{rows[1]}")
  }
  guard @json.parse(rows[2])
    is {
      "sample": Number(96000.0, ..),
      "seconds": Number(2.0, ..),
      "part": { "name": String("intro"), "section": String("s1"), .. },
      "layers": Array([String("a")]),
      ..
    } else {
    fail("unexpected overlap row 2: \{rows[2]}")
  }
}

///|
test "onset events emits null note for microtonal pitches" {
  let rows = rows_of("bpm(120); note(\"60.5\").s(\"triangle\")")
  assert_eq(rows.length(), 1)
  guard @json.parse(rows[0]) is { "pitch": Number(60.5, ..), "note": Null, .. } else {
    fail("unexpected microtonal row: \{rows[0]}")
  }
}

///|
test "part_json and resolve_layers reject out-of-range metadata instead of falling back" {
  try part_json(3, [], 0) catch {
    InvalidOnset(3) => ()
    error => raise error
  } noraise {
    _ => fail("expected InvalidOnset for out-of-range part_index")
  }
  try resolve_layers(5, Map([]), [99L][:]) catch {
    InvalidOnset(5) => ()
    error => raise error
  } noraise {
    _ => fail("expected InvalidOnset for unknown definition serial")
  }
}

///|
test "onset events distinguishes part_id entries that share the same display name and section" {
  let source =
    #|let hit = note("c4").s("triangle");
    #|song(
    #|  bpm(120),
    #|  section("a", 1, hit),
    #|  part_id("left", "shared", "a", 0),
    #|  part_id("right", "shared", "a", 0)
    #|)
  let mix = rendered(source, log=true)
  let rows = lines_of(mix.whole.onsets)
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
        ..
      },
      "layers": Array([String("hit")]),
      ..
    } else {
    fail("unexpected right part_id row: \{rows[1]}")
  }
}

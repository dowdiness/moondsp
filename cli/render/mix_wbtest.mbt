///|
fn accepted(
  text : String,
  samples~ : ArrayView[@sample_files.Entry] = [],
) -> @check.AcceptedScore raise {
  match @check.check(text, samples~) {
    Accepted(score) => score
    Refused(refusal) => fail(refusal.message())
  }
}

///|
/// An accepted score with its waveforms from the built-in bank.
fn loaded(text : String) -> @check.AcceptedScore raise {
  let score = accepted(text)
  for sample in score.cue.samples() {
    let pcm : PCM = match sample.waveform {
      Generated(generator) =>
        { values: @presets.generate(generator, offline_rate()), layout: Mono, }
      External | File(_) => fail("expected a built-in sample")
      Bundled => {
        let bytes = @recordings.file(sample.sound.name())
        PCM::decode(sample, bytes.map(bytes => (bytes, Preserve)))
      }
    }
    pcm.register(score.store, sample)
  }
  score
}

///|
test "a preserved file that only fits in mono is refused without fallback" {
  let sample = @presets.recorded()[0]
  let store = try! @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(2),
    capacity=ScalarCount(2),
  )
  let bytes = @wav.encode(format=IeeeF64, sample_rate=RATE, channels=2, samples=[
    0.5, -0.5, 0.0, 0.0,
  ])
  try
    PCM::decode(sample, Some((bytes, Preserve))).register(store, sample)
  catch {
    UnusableSample(_, @presets.SampleRefused::Limit(_, Memory)) => ()
    error => raise error
  } noraise {
    _ => fail("stereo needs four scalars")
  }
  PCM::decode(sample, Some((bytes, Mono))).register(store, sample)
}

///|
test "converted length refusal retains the sample and the store diagnostic" {
  let sample = @presets.recorded()[0]
  let store = accepted("silence()").store
  // At 1 Hz, 31 frames exceed the host's 30 seconds at 48 kHz. Conversion
  // would fail on the first value if admission happened after making PCM.
  let bytes = @wav.encode(
    format=IeeeF64,
    sample_rate=1,
    channels=1,
    samples=Array::make(31, 1.0e300),
  )
  try
    PCM::decode(sample, Some((bytes, Preserve))).register(store, sample)
  catch {
    UnusableSample(s, @presets.SampleRefused::Limit(refused, Length)) =>
      assert_true(s == sample && refused == sample)
    error => raise error
  } noraise {
    _ => fail("expected a waveform length refusal")
  }
}

///|
fn rendered(text : String, log~ : Bool = false) -> Rendering raise {
  performed(text, log~).finish()
}

///|
fn performed(text : String, log~ : Bool = false) -> Performance raise {
  let job = Job(loaded(text))
  let performance = job.start(log~, notes=false)
  defer job.stop()
  while performance.next_block() {
    ()
  }
  performance
}

///|
/// With each layer over all of the score, also where no part uses it.
fn rendered_with_wholes(text : String) -> (Rendering, Array[Level]) raise {
  let performance = performed(text)
  let meter = performance.meter
  let whole = (0, meter.spec.frames)
  let wholes = [ for layer in meter.layers => meter.level(layer, [whole]) ]
  (performance.finish(), wholes)
}

///|
/// A dry layer that sounds alone measures what the mix would without it.
fn assert_level(level : Level, expected : Level) -> Unit raise {
  assert_eq(level.frames, expected.frames)
  assert_eq(level.onsets, expected.onsets)
  assert_eq(level.leading_silence, expected.leading_silence)
  // The mix rounds each sample to a Float, and a layer does not.
  assert_true((level.peak - expected.peak).abs() < 2.4e-7)
  assert_true((level.rms - expected.rms).abs() < 2.4e-7)
}

///|
fn assert_layer(
  layer : Layer,
  whole : Level,
  reference : Rendering,
) -> Unit raise {
  let body = reference.stats
  assert_level(whole, body.level)
  assert_eq(layer.sections.length(), reference.sections.length())
  for i, section in reference.sections {
    if layer.sections[i] is Some(level) {
      assert_level(level, section.stats.level)
    } else {
      // The part does not use the layer.
      assert_eq(section.stats.level.onsets, 0)
    }
  }
  // Its brightness is that of the parts that use it, one after the other.
  let cuts = cuts(reference.spec)
  let joined = []
  let joins = []
  for i in 0..<(cuts.length() - 1) {
    let (start, end) = (cuts[i], cuts[i + 1])
    let is_used = reference.spec.parts
      .mapi((p, run) => {
        layer.sections[p] is Some(_) && run.start <= start && end <= run.end
      })
      .contains(true)
    if is_used {
      joined.append(reference.whole.samples[start * 2:end * 2])
      joins.push(joined.length() / 2)
    }
  }
  let played = Stats::analyze(
    joined[:],
    onsets=0,
    cuts=FixedArray::from_array(joins[:]),
  )
  match (layer.brightness, played.brightness) {
    (Some(a), Some(b)) => assert_true((a / b - 1.0).abs() < 1.0e-3)
    (a, b) => assert_eq(a, b)
  }
}

///|
fn silent_warnings(rendering : Rendering) -> Array[String] {
  rendering.to_lines().filter(line => line.has_prefix("Warning"))
}

///|
test "the ring never turns the next pass of a song into a silent layer warning" {
  let source =
    #|let kick = s("bd").gain(0);
    #|let hat = s("hh").room(0.5);
    #|song(bpm(480), section("a", 1, kick), section("b", 1, hat),
    #|  part("first", "a"), part("next", "b")).repeat()
  let ring = rendered(source)
  assert_true(ring.tail_frames > 0)
  assert_eq(ring.stats.level.onsets, 2)
  assert_eq(ring.sections.map(section => section.part), ["first", "next"])
  assert_eq(silent_warnings(ring), [
    "Warning at 1:5: kick makes no sound in part first",
  ])
}

///|
test "the ring keeps the compiled gate, controls and effects without ducking on the next kick" {
  let lead =
    #|let lead = note("C4").slow(2).gate(0.8).release(0.05).pan(saw).duck(1).delay(0.6).room(0.3);
    #|let kick = s("bd").slow(2).gain(0);
    #|let both = lead + kick;
  // The song has no next kick, so nothing can duck the sound it leaves.
  let once = rendered(
    "\{lead}song(bpm(480), section(\"a\", 2, both), part(\"p\", \"a\"))",
  )
  let ring = rendered("bpm(480); \{lead}both")
  let next = rendered(
    "\{lead}song(bpm(480), section(\"a\", 4, both), part(\"p\", \"a\"))",
  )
  let body = 2 * RATE / 2 * 2
  assert_eq(ring.whole.samples.length() - ring.tail_frames * 2, body)
  assert_true(ring.whole.samples == once.whole.samples)
  assert_true(ring.whole.samples[body:].any(s => s.abs() > 0.001))
  assert_true(ring.whole.samples[:body] == next.whole.samples[:body])
  assert_true(
    ring.whole.samples[body:] !=
    next.whole.samples[body:ring.whole.samples.length()],
  )
  assert_eq(ring.layers.map(layer => layer.level.unwrap().onsets), [1, 1, 2])
  assert_eq(ring.stats.level.onsets, 2)
  assert_eq(next.stats.level.onsets, 4)
}

///|
fn gen_bpm() -> @cqc.Generator[Int32] {
  @cqc.elements([96, 120, 150, 240, 480])
}

///|
fn gen_pattern() -> @cqc.Generator[String] {
  @cqc.elements([
    "s(\"bd hh sd hh\")", "note(\"60 [64 67]\").pan(\"-1 1\").room(0.5).delay(0.4)",
    "chord(\"Dm7 G7\").s(\"pad\").release(0.5)", "note(\"C4 E4\").s(\"piano_c4\")",
    "s(\"hh*8\").degradeBy(0.4)",
  ])
}

///|
test "prop: a pattern renders exactly its cycles at its tempo" {
  @qc.quick_check(
    @qc.forall(gen_bpm().zip(gen_pattern()), t => {
      let (bpm, pattern) = t
      let r = rendered("bpm(\{bpm});\n\{pattern}") catch { _ => return false }
      guard r.spec.extent.cycles() is { numerator, denominator: 1L, } else {
        return false
      }
      let frames = numerator.to_int() * 4 * 60 * RATE / bpm
      r.stats.level.frames == frames &&
      r.whole.frames() == frames + r.tail_frames &&
      r.sections.is_empty() &&
      r.accepted.cue.score().bpm() == bpm.to_double()
    }),
    max_success=6,
  )
}

///|
test "prop: playing for longer only extends the same samples" {
  @qc.quick_check(
    @qc.forall(gen_pattern().zip(gen_bpm()), t => {
      let (pattern, bpm) = t
      let song = cycles => {
        rendered(
          "song(bpm(\{bpm}), section(\"a\", \{cycles}, \{pattern}), part(\"p\", \"a\"))",
        )
      }
      let (short, long) = (song(1), song(2)) catch { _ => return false }
      let body = short.stats.level.frames
      body * 2 == long.stats.level.frames &&
      short.whole.samples[:body * 2] == long.whole.samples[:body * 2]
    }),
    max_success=4,
  )
}

///|
test "prop: the WAV file holds the rendered samples, each at its nearest 16-bit step" {
  @qc.quick_check(
    @qc.forall(gen_pattern(), pattern => {
      let r = rendered("bpm(240);\n\{pattern}") catch { _ => return false }
      let bytes = r.whole.encode_wav() catch { _ => return false }
      let wav = @wav.decode(bytes) catch { _ => return false }
      wav.channels == 2 &&
      wav.sample_rate == RATE &&
      wav.source_format is PcmI16 &&
      wav.samples.length() == r.whole.samples.length() &&
      wav.samples
      .iter()
      .zip(r.whole.samples.iter())
      .all(p => (p.0 - p.1.to_double()).abs() <= 0.5 / 32768.0)
    }),
    max_success=3,
  )
}

///|
fn gen_song() -> @cqc.Generator[(String, Array[(String, Int32)])] {
  gen_pattern()
  .array_with_size(3)
  .flat_map(bodies => {
    @cqc.int_range(1, 4, inclusive=false).flat_map(count => {
      @cqc.int_range(1, 3, inclusive=false)
      .array_with_size(count)
      .map(lengths => {
        let sections = lengths.mapi((i, n) => ("s\{i}", n))
        let defs = sections
          .mapi((i, s) => "section(\"\{s.0}\",\{s.1},\{bodies[i]})")
          .join(",")
        let parts = sections
          .mapi((i, s) => "part(\"p\{i}\",\"\{s.0}\")")
          .join(",")
        ("song(bpm(240),\{defs},\{parts})", sections)
      })
    })
  })
}

///|
/// The frames that a section covers.
fn frames(r : Rendering, section : Section) -> (Int32, Int32) {
  let at = (cycle : @time.Rational) => {
    (cycle.to_double() * RATE.to_double() * 240.0 / r.accepted.cue.score().bpm())
    .round()
    .to_int()
  }
  (at(section.cycles.start), at(section.cycles.end))
}

///|
test "prop: a song's sections are its parts in order, tiling the song up to the tail" {
  @qc.quick_check(
    @qc.forall(gen_song(), t => {
      let (text, expected) = t
      let r = rendered(text) catch { _ => return false }
      let cycle = RATE
      let mut start = 0
      let tiled = r.sections.length() == expected.length() &&
        r.sections
        .mapi((i, s) => (i, s))
        .all(p => {
          let (i, s) = p
          let ok = s.part == "p\{i}" &&
            s.name == expected[i].0 &&
            frames(r, s) == (start, start + expected[i].1 * cycle)
          start += expected[i].1 * cycle
          ok
        })
      tiled &&
      r.stats.level.frames == start &&
      r.sections.fold(init=0, (n, s) => n + s.stats.level.onsets) ==
      r.stats.level.onsets &&
      r.sections.all(s => {
        let (start, end) = frames(r, s)
        s.stats ==
        Stats::analyze(
          r.whole.samples[start * 2:end * 2],
          onsets=s.stats.level.onsets,
        )
      })
    }),
    max_success=5,
  )
}

///|
test "prop: onsets count every note played, each chord tone once" {
  let gen = @cqc.int_range(1, 8, inclusive=false).zip(
    @cqc.int_range(1, 3, inclusive=false).zip(@cqc.elements([false, true])),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (n, (cycles, as_chord)) = t
      let (text, per_event) = if as_chord {
        ("chord(\"Am7*\{n}\").s(\"pad\")", 4)
      } else {
        ("s(\"bd*\{n}\")", 1)
      }
      let r = rendered(
        "song(bpm(240), section(\"a\", \{cycles}, \{text}), part(\"p\", \"a\"))",
      ) catch {
        _ => return false
      }
      r.stats.level.onsets == n * cycles * per_event &&
      (r.stats.level.notes_per_second(RATE) -
      (n * cycles * per_event).to_double() / cycles.to_double()).abs() <
      1.0e-9
    }),
    max_success=6,
  )
}

///|
test "oversized render duration is rejected before rendering layers" {
  for repeat in ["", ".repeat()"] {
    let source = "song(bpm(480), section(\"a\", 1000000, s(\"bd\")), part(\"p\", \"a\"))\{repeat}"
    try rendered(source) catch {
      OutOfBounds(TooLong) => ()
      error => fail("expected TooLong, got \{error}")
    } noraise {
      _ => fail("expected the render to reject an oversized frame count")
    }
  }
}

///|
test "prop: layer reports match independent solo songs without changing the mix" {
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let hits = 1 + (seed % 4).reinterpret_as_int()
      let drum = "s(\"bd*\{hits}\")"
      let song = (first : String, second : String) => {
        "song(bpm(480),section(\"a\",1,\{first}),section(\"b\",1,\{second}),part(\"p\",\"a\"),part(\"q\",\"b\"))"
      }
      for inline in [false, true] {
        let extra = if inline { "s(\"hh\").gain(0.00001)" } else { "silence()" }
        let group = "stack(\{drum},s(\"sd\"))"
        let mix = "let kick = \{drum};\nlet beat = stack(kick,s(\"sd\"));\nlet muted = silence();\n" +
          song(
            "stack(beat.gain(0.25),beat.gain(0.125))",
            "stack(kick,muted,\{extra})",
          )
        let (report, wholes) = rendered_with_wholes(mix)
        let plain = rendered(mix)
        assert_eq(report.whole.samples, plain.whole.samples)
        @debug.assert_eq(report.stats, plain.stats)
        @debug.assert_eq(report.sections, plain.sections)
        let solos = [
          ("kick", song("stack(\{drum}.gain(0.25),\{drum}.gain(0.125))", drum)),
          (
            "beat",
            song("stack(\{group}.gain(0.25),\{group}.gain(0.125))", "silence()"),
          ),
          ("muted", song("silence()", "silence()")),
        ]
        if inline {
          solos.push(("(rest)", song("silence()", extra)))
        }
        assert_eq(report.layers.length(), solos.length())
        for i, solo in solos {
          let (name, source) = solo
          let expected = rendered(source)
          let layer = report.layers[i]
          assert_eq(layer.name, name)
          assert_layer(layer, wholes[i], expected)
        }
      }
    },
    max_success=3,
  )
}

///|
test "render with layers reports group let declarations and active-part layer density in text" {
  let source =
    #|// let ignored = s("bd");
    #|let kick = s("bd ~ sd ~").gain(0.5);
    #|let hats = s("hh*4").gain(0.2);
    #|let beat = stack(kick, hats);
    #|let keys = note("C4 E4").s("piano_c4");
    #|song(
    #|  bpm(240),
    #|  section("a", 1, beat),
    #|  section("b", 1, stack(beat, keys)),
    #|  part("p1", "a"),
    #|  part("p2", "b")
    #|)
  let r = rendered(source)
  assert_eq(r.layers.map(l => l.name), ["kick", "hats", "beat", "keys"])
  let beat = r.layers[2]
  let keys = r.layers[3]
  assert_eq(beat.sections.length(), 2)
  assert_true(beat.level.unwrap().onsets > 0)
  assert_true(keys.sections[0] is None)
  assert_eq(keys.sections[1].unwrap().onsets, 2)
  // Two notes over the second that part p2 lasts, not over both parts.
  let row = r
    .to_lines()
    .iter()
    .find_first(line => line.contains("  keys "))
    .unwrap()
  assert_true(row.contains("  2.0  "), msg=row)
  assert_true(row.has_suffix("  p2"), msg=row)
}

///|
test "layer warnings tell a silent use from a part without the layer" {
  let source =
    #|let ring = s("bd").room(1);
    #|let muted = s("kalimba_g5").begin(0.75).end(0.25);
    #|let rests = s("~");
    #|let alias = rests;
    #|let unused = s("~");
    #|let audible = stack(muted, s("hh"));
    #|song(
    #|  bpm(480),
    #|  section("a", 1/8, ring),
    #|  section("b", 1/8, stack(audible, alias)),
    #|  section("later", 1, unused),
    #|  part("intro", "a"), part("quiet", "b"), part("outside", "later", 1)
    #|)
  let r = rendered(source)
  assert_true(r.layers[0].sections[1] is None)
  assert_true(r.layers[1].sections[1].unwrap().onsets > 0)
  assert_eq(r.layers[1].sections[1].unwrap().peak, 0.0)
  assert_eq(r.layers[2].sections[1].unwrap().onsets, 0)
  assert_eq(silent_warnings(r), [
    "Warning at 2:5: muted makes no sound in part quiet", "Warning at 3:5: rests makes no sound in part quiet",
    "Warning at 4:5: alias makes no sound in part quiet", "Warning at 5:5: unused makes no sound in part outside",
  ])
}

///|
test "the table and warnings use the same identity for otherwise identical parts" {
  let source =
    #|let muted = s("~");
    #|song(bpm(480), section("a", 1/4, muted),
    #|  part_id("left", "shared", "a", 0),
    #|  part_id("right", "shared", "a", 0)
    #|)
  let r = rendered(source)
  assert_eq(silent_warnings(r), [
    "Warning at 1:5: muted makes no sound in parts shared [left], shared [right]",
  ])
  let text = r.to_lines().join("\n")
  assert_true(text.contains("\nshared [left]   a"))
  assert_true(text.contains("\nshared [right]  a"))
}

///|
test "warnings isolate overlapping and repeated parts by ID, not table window" {
  let source =
    #|let hit = note("C4").s("pad").release(1);
    #|song(
    #|  bpm(480),
    #|  section("live", 1/4, hit),
    #|  section("muted", 1/4, hit.gain(0)),
    #|  section("after", 1/2, hit.gain(0)),
    #|  part_id("playing", "shared", "live", 0),
    #|  part_id("muted-id", "shared", "muted", 0),
    #|  part("tail", "after", 1/4)
    #|).repeat()
  let r = rendered(source)
  // The volume table still includes the overlapping part and the prior tail.
  let layer = r.layers[0]
  assert_eq(layer.sections[0].unwrap(), layer.sections[1].unwrap())
  assert_true(layer.sections[1].unwrap().peak > 1.0 / 32768.0)
  assert_true(layer.sections[2].unwrap().peak > 1.0 / 32768.0)
  assert_eq(r.sections.map(s => s.part_id.0), ["playing", "muted-id", "tail"])
  assert_eq(silent_warnings(r), [
    "Warning at 1:5: hit makes no sound in parts shared [muted-id], tail",
  ])
}

///|
test "standalone layer warnings include references in later overlay lines" {
  let source =
    #|bpm(480);
    #|// let decoy = s("sd");
    #|let muted = /* prefix */ (s("bd").gain(0)) /* suffix */;
    #|let unused = s("~");
    #|s("hh")
    #|$: muted
  let with_layers = rendered(source)
  assert_eq(with_layers.layers.map(layer => layer.name), ["muted", "s(\"hh\")"])
  assert_eq(silent_warnings(with_layers), [
    "Warning at 3:5: muted makes no sound",
  ])
}

///|
test "a layer keeps only its reference route, with enclosing transforms and repeated placements" {
  let arrangement =
    #|song(bpm(960),
    #|  section("a", 2, BODY),
    #|  part("p", "a", 1), part("q", "a", 3)
    #|).repeat()
  let source =
    #|let hit = s("~ bd");
    #|let local = hit.slow(2);
    #|let group = stack(local, s("hh").slow(3)).gain(0.25).pan(-1);
  let (mix, wholes) = rendered_with_wholes(
    source +
    "\n" +
    arrangement.replace(old="BODY", new="stack(group, hit.fast(2).pan(1))"),
  )
  let reference = rendered(
    arrangement.replace(
      old="BODY",
      new="s(\"~ bd\").slow(2).gain(0.25).pan(-1)",
    ),
  )
  guard mix.layers.search_by(layer => layer.name == "local") is Some(found) else {
    fail("expected local layer")
  }
  assert_eq(wholes[found].onsets, 2)
  assert_layer(mix.layers[found], wholes[found], reference)
}

///|
test "rendering a sample with .delay() adds stereo delay tail energy" {
  let dry = rendered("bpm(480); s(\"ping\").slow(2)")
  let wet = rendered("bpm(480); s(\"ping\").slow(2).delay(0.8)")
  let mut diff_energy = 0.0
  for i in 0..<(dry.stats.level.frames * 2) {
    let d = wet.whole.samples[i].to_double() - dry.whole.samples[i].to_double()
    diff_energy += d * d
  }
  assert_true(diff_energy > 0.01)
}

///|
test "top-level delay() declaration shapes shared stereo delay tail energy" {
  let short_dark = rendered(
    "delay(0.5, 0.5, 0.1, 0.85); bpm(480); s(\"ping\").slow(4).delay(0.8)",
  )
  let long_bright = rendered(
    "delay(0.5, 0.5, 0.8, 0.1); bpm(480); s(\"ping\").slow(4).delay(0.8)",
  )
  let mut energy_short = 0.0
  let mut energy_long = 0.0
  for i in 0..<(short_dark.stats.level.frames * 2) {
    let a = short_dark.whole.samples[i].to_double()
    let b = long_bright.whole.samples[i].to_double()
    energy_short += a * a
    energy_long += b * b
  }
  assert_true(energy_long > energy_short * 1.15)
}

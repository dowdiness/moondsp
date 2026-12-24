///|
fn sample_store(
  bank : Map[String, Bytes],
) -> @moondsp.SampleStore raise RenderFailure {
  let store = generated_store(@sound.Catalog::standard())
  for sample in @sounds.recorded() {
    load(
      store,
      sample,
      bank.get(sample.sound.name()).map(bytes => (bytes, Preserve)),
    )
  }
  store
}

///|
test "a preserved file that only fits in mono is refused without fallback" {
  let sample = @sounds.recorded()[0]
  let store = try! @moondsp.SampleStore(
    max_entries=64,
    max_frames=FrameCount(2),
    capacity=ScalarCount(2),
  )
  let bytes = @wav.encode(format=IeeeF64, sample_rate=RATE, channels=2, samples=[
    0.5, -0.5, 0.0, 0.0,
  ])
  try load(store, sample, Some((bytes, Preserve))) catch {
    UnusableSample(_, @sounds.SampleRefused::Limit(_, Memory)) => ()
    error => raise error
  } noraise {
    _ => fail("stereo needs four scalars")
  }
  load(store, sample, Some((bytes, Mono)))
}

///|
test "converted length refusal retains the sample and the store diagnostic" {
  let sample = @sounds.recorded()[0]
  let store = generated_store(@sound.Catalog::standard())
  // At 1 Hz, 31 frames exceed the host's 30 seconds at 48 kHz. Conversion
  // would fail on the first value if admission happened after making PCM.
  let bytes = @wav.encode(
    format=IeeeF64,
    sample_rate=1,
    channels=1,
    samples=Array::make(31, 1.0e300),
  )
  try load(store, sample, Some((bytes, Preserve))) catch {
    UnusableSample(s, @sounds.SampleRefused::Limit(refused, Length)) =>
      assert_true(s == sample && refused == sample)
    error => raise error
  } noraise {
    _ => fail("expected a waveform length refusal")
  }
}

///|
fn rendered(
  text : String,
  bank : Map[String, Bytes],
  cycles? : Int32,
  ending~ : @offline.Ending = Cut,
  layers~ : Bool = false,
) -> Rendering raise {
  let cycles = cycles.map(n => Cycles(n))
  let job = prepare(text, sample_store(bank), cycles?, ending~, layers~)
  let performance = job.start()
  defer performance.stop()
  while performance.next_block() {
    ()
  }
  performance.finish()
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
fn assert_layer(layer : Layer, reference : Rendering) -> Unit raise {
  assert_level(layer.level, reference.stats.level)
  assert_eq(layer.sections.length(), reference.sections.length())
  for i, section in reference.sections {
    assert_level(layer.sections[i], section.stats.level)
  }
  match (layer.brightness, reference.stats.brightness) {
    (Some(a), Some(b)) => assert_true((a / b - 1.0).abs() < 1.0e-3)
    (a, b) => assert_eq(a, b)
  }
}

///|
fn silent_warnings(rendering : Rendering) -> Array[String] {
  rendering
  .to_lines(path="test.mini", wav=None)
  .filter(line => line.has_prefix("warning:"))
}

///|
test "a release never turns the next part into a silent layer warning" {
  let source =
    #|let kick = s("bd").gain(0);
    #|song(bpm(480), section("a", 1, silence()), section("b", 1, kick),
    #|  part("first", "a"), part("next", "b"))
  let bank = @bank.files()
  let ring = rendered(
    source,
    bank,
    cycles=1,
    ending=LetRing(Cycles(1)),
    layers=true,
  )
  let next = rendered(
    source,
    bank,
    cycles=1,
    ending=KeepPlaying(Cycles(1)),
    layers=true,
  )
  assert_eq(ring.stats.level.onsets, 0)
  assert_eq(ring.sections.map(section => section.part), ["first"])
  assert_true(ring.layers[0].silent.is_empty())
  assert_eq(next.stats.level.onsets, 1)
  assert_eq(next.sections.map(section => section.part), ["first", "next"])
  assert_eq(next.layers[0].silent.map(run => run.map(run => run.part.name)), [
    Some("next"),
  ])
}

///|
test "a release keeps the compiled gate, controls and effects without ducking on the next kick" {
  let lead =
    #|bpm(480);
    #|let lead = note("C4").slow(2).gate(0.8).release(0.05).pan(saw).duck(1).delay(0.6).room(0.3)
    #|         + s("~ ~ ~ bd ~ ~ ~ ~").slow(2).gain(0);
  let source = lead + "let kick = s(\"~ bd\").slow(2).gain(0); lead + kick"
  let bank = @bank.files()
  let reference = rendered(lead + "lead", bank, cycles=2)
  let ring = rendered(
    source,
    bank,
    cycles=1,
    ending=LetRing(Cycles(1)),
    layers=true,
  )
  let next = rendered(source, bank, cycles=1, ending=KeepPlaying(Cycles(1)))
  assert_true(ring.samples == reference.samples)
  assert_true(ring.samples[48000:].any(s => s.abs() > 0.001))
  assert_true(ring.samples[:48000] == next.samples[:48000])
  assert_true(ring.samples[48000:] != next.samples[48000:])
  assert_eq(ring.layers[0].level.onsets, reference.stats.level.onsets)
  assert_eq(ring.layers[1].level.onsets, 0)
  assert_eq(ring.stats.level.onsets, 2)
  assert_eq(next.stats.level.onsets, 3)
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
test "prop: a pattern renders exactly its cycles at its tempo, then the tail" {
  let bank = @bank.files()
  let gen = gen_bpm().zip(
    gen_pattern().zip(
      @cqc.int_range(1, 3, inclusive=false).zip(
        @cqc.int_range(0, 4, inclusive=false),
      ),
    ),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (bpm, (pattern, (cycles, tenths))) = t
      let tail_seconds = tenths.to_double() / 10.0
      let r = rendered(
        "bpm(\{bpm});\n\{pattern}",
        bank,
        cycles~,
        ending=LetRing(Seconds(tail_seconds)),
      ) catch {
        _ => return false
      }
      let frames = cycles * 4 * 60 * RATE / bpm + tenths * RATE / 10
      r.stats.level.frames == frames &&
      r.tail_frames == tenths * RATE / 10 &&
      r.sections.is_empty() &&
      r.bpm == bpm.to_double()
    }),
    max_success=6,
  )
}

///|
test "prop: rendering more cycles only extends the same samples" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_pattern().zip(gen_bpm()), t => {
      let (pattern, bpm) = t
      let text = "bpm(\{bpm});\n\{pattern}"
      let (short, long) = (
        rendered(text, bank, cycles=1),
        rendered(text, bank, cycles=2),
      ) catch {
        _ => return false
      }
      short.samples.length() * 2 == long.samples.length() &&
      short.samples == long.samples[:short.samples.length()]
    }),
    max_success=4,
  )
}

///|
test "prop: the WAV file decodes to the rendered samples at 32-bit float" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_pattern(), pattern => {
      let r = rendered(
        "bpm(240);\n\{pattern}",
        bank,
        cycles=1,
        ending=LetRing(Seconds(0.1)),
      ) catch {
        _ => return false
      }
      let pcm = r.samples
      let wide = Array::makei(pcm.length(), i => pcm[i].to_double())
      let reference = @wav.encode(
        format=IeeeF32,
        sample_rate=RATE,
        channels=2,
        samples=wide[:],
      ) catch {
        _ => return false
      }
      let encoded = r.encode_wav() catch { _ => return false }
      let bytes = encoded.bytes
      let wav = @wav.decode(bytes) catch { _ => return false }
      bytes == reference &&
      wav.channels() == 2 &&
      wav.sample_rate() == RATE &&
      wav.source_format() is IeeeF32 &&
      wav.samples().length() == r.samples.length() &&
      wav
      .samples()
      .iter()
      .zip(r.samples.iter())
      .all(p => p.0 == p.1.to_double())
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
test "prop: a song's sections are its parts in order, tiling the song up to the tail" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_song().zip(@cqc.int_range(0, 3, inclusive=false)), t => {
      let ((text, expected), tenths) = t
      let r = rendered(
        text,
        bank,
        ending=LetRing(Seconds(tenths.to_double() / 10.0)),
      ) catch {
        _ => return false
      }
      let cycle = RATE
      let mut start = 0
      let tiled = r.sections.length() == expected.length() &&
        r.sections
        .mapi((i, s) => (i, s))
        .all(p => {
          let (i, s) = p
          let ok = s.part == "p\{i}" &&
            s.name == expected[i].0 &&
            s.start == start &&
            s.end == start + expected[i].1 * cycle
          start = s.end
          ok
        })
      tiled &&
      r.stats.level.frames == start + tenths * RATE / 10 &&
      r.sections.fold(init=0, (n, s) => n + s.stats.level.onsets) ==
      r.stats.level.onsets &&
      r.sections.all(s => {
        s.stats ==
        Stats::analyze(
          r.samples[s.start * 2:s.end * 2],
          onsets=s.stats.level.onsets,
        )
      })
    }),
    max_success=5,
  )
}

///|
test "a refused score is not rendered, and carries check's refusal" {
  let bank = @bank.files()
  let sources = ["note(\"c4 ?? e4\")", "bpm(5000);\ns(\"bd\")", "s(\"bd\""]
  for text in sources {
    let player = @check.player(sample_rate=RATE, block_size=BLOCK)
    guard @check.check(text, player) is Refused(checked) else {
      fail("expected check to refuse \{text}")
    }
    try
      prepare(
        text,
        sample_store(bank),
        cycles=Cycles(1),
        ending=Cut,
        layers=false,
      )
    catch {
      Refused(refused) => assert_eq(refused, checked)
      error => raise error
    } noraise {
      _ => fail("expected matching refusal for \{text}")
    }
  }
}

///|
test "prop: onsets count every note played, each chord tone once" {
  let bank = @bank.files()
  let gen = @cqc.int_range(1, 8, inclusive=false).zip(
    @cqc.int_range(1, 3, inclusive=false).zip(@cqc.elements([false, true])),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (n, (cycles, as_chord)) = t
      let (text, per_event) = if as_chord {
        ("bpm(240);\nchord(\"Am7*\{n}\").s(\"pad\")", 4)
      } else {
        ("bpm(240);\ns(\"bd*\{n}\")", 1)
      }
      let r = rendered(text, bank, cycles~) catch { _ => return false }
      r.stats.level.onsets == n * cycles * per_event &&
      (r.stats.level.notes_per_second(RATE) -
      (n * cycles * per_event).to_double() / cycles.to_double()).abs() <
      1.0e-9
    }),
    max_success=6,
  )
}

///|
test "prop: a render stops at a missing sample or an endless score, and names it" {
  let recorded = @sounds.recorded()
  let gen = gen_pattern().zip(
    @cqc.int_range(-1, recorded.length(), inclusive=false),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (pattern, missing) = t
      let bank = @bank.files()
      if missing >= 0 {
        bank.remove(recorded[missing].sound.name())
      }
      let failure = try {
        prepare(pattern, sample_store(bank), ending=Cut, layers=false) |> ignore
        return false
      } catch {
        failure => failure
      }
      match failure {
        MissingSample(sample) => missing >= 0 && sample == recorded[missing]
        Endless => missing < 0
        _ => false
      }
    }),
    max_success=12,
  )
}

///|
test "prop: cycles that cut a song short keep only the parts begun, cut at the end" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_song().zip(@cqc.int_range(1, 4, inclusive=false)), t => {
      let ((text, expected), cycles) = t
      let r = rendered(text, bank, cycles~) catch { _ => return false }
      let cycle = RATE
      let end = cycles * cycle
      let mut start = 0
      let kept = []
      for i, s in expected {
        if start < end {
          kept.push(
            ("p\{i}", s.0, start, @cmp.minimum(start + s.1 * cycle, end)),
          )
        }
        start += s.1 * cycle
      }
      r.stats.level.frames == end &&
      r.sections.map(s => (s.part, s.name, s.start, s.end)) == kept
    }),
    max_success=6,
  )
}

///|
test "cutting a song short skips out-of-range parts without truncating declaration order" {
  let source =
    #|let muted = s("bd").gain(0);
    #|song(
    #|  bpm(480),
    #|  section("a", 1, muted),
    #|  section("tiny", 1/100000, muted),
    #|  part("later", "a", 8),
    #|  part("middle", "a", 1/2),
    #|  part("subframe", "tiny", 1/100000),
    #|  part("boundary", "a", 1),
    #|  part("early", "a", 0)
    #|)
  let r = rendered(source, @bank.files(), cycles=1, layers=true)
  let end = RATE / 2
  assert_eq(r.sections.map(s => (s.part, s.start, s.end)), [
    ("middle", end / 2, end),
    ("early", 0, end),
  ])
  let text = r.to_lines(path="test.mini", wav=None).join("\n")
  assert_eq(text.split("\n").filter(l => l.has_prefix("warning:")).collect(), [
    "warning: layer 'muted' is silent in part 'early' (section 'a', repeat 1, 0.000 s)",
  ])
}

///|
#derive(Debug)
priv enum OversizedSectionKind {
  Plain(Int32)
  Repeating(Int32)
}

///|
impl @cqc.Arbitrary for OversizedSectionKind with fn arbitrary(size, rs) {
  @cqc.frequency([
    (1, @cqc.int_range(50000, 550000, inclusive=false).map(v => Plain(v))),
    (
      1,
      @cqc.int_range(100000000, 300000000, inclusive=false).map(v => {
        Repeating(v)
      }),
    ),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for OversizedSectionKind with fn shrink(self) {
  match self {
    Plain(n) =>
      @cqc.Shrink::shrink(n - 50000)
      .filter(d => d >= 0)
      .map(d => Plain(50000 + d))
    Repeating(n) =>
      @cqc.Shrink::shrink(n - 100000000)
      .filter(d => d >= 0)
      .map(d => Repeating(100000000 + d))
  }
}

///|
#derive(Debug)
priv struct RenderCycles(Int32)

///|
impl @cqc.Arbitrary for RenderCycles with fn arbitrary(size, rs) {
  RenderCycles(@cqc.int_range(1, 2, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for RenderCycles with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 1).map(v => RenderCycles(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OversizedSectionClampCase {
  section : OversizedSectionKind
  render_cycles : RenderCycles
}

///|
fn OversizedSectionClampCase::source(
  self : OversizedSectionClampCase,
) -> String {
  match self.section {
    Plain(sc) =>
      "song(bpm(240), section(\"a\", \{sc}, s(\"bd\")), part(\"p\", \"a\"))"
    Repeating(sc) =>
      "song(bpm(240), section(\"a\", \{sc}, s(\"bd\")), part(\"p\", \"a\")).repeat()"
  }
}

///|
test "section end past Int32::max_value or transport horizon clamps cleanly" {
  let bank = @bank.files()
  @cqc.check(
    (c : OversizedSectionClampCase) => {
      let r = rendered(c.source(), bank, cycles=c.render_cycles.0)
      let expected_frames = RATE * c.render_cycles.0
      assert_eq(r.stats.level.frames, expected_frames)
      assert_eq(r.sections.length(), 1)
      assert_eq(r.sections[0].part, "p")
      assert_eq(r.sections[0].name, "a")
      assert_eq(r.sections[0].start, 0)
      assert_eq(r.sections[0].end, expected_frames)
      assert_eq(r.sections[0].stats, r.stats)
      true
    },
    observe=c => {
      [
        @cqc.classify(c.section is Repeating(_), "repeating past transport"),
        @cqc.classify(c.section is Plain(_), "plain past Int32 max"),
      ]
    },
    counterexample_context=c => "\{c.source()} (cycles=\{c.render_cycles.0})",
    count=14,
  )
}

///|
test "oversized render duration is rejected before rendering layers" {
  let source = "bpm(480); let hit = s(\"bd\"); hit"
  try rendered(source, @bank.files(), cycles=1000000, layers=true) catch {
    TooLong => ()
    error => fail("expected TooLong, got \{error}")
  } noraise {
    _ => fail("expected the render to reject an oversized frame count")
  }
}

///|
test "prop: layer reports match independent solo songs without changing the mix" {
  let bank = @bank.files()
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
        let report = rendered(mix, bank, layers=true)
        let plain = rendered(mix, bank)
        assert_eq(report.samples, plain.samples)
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
          let expected = rendered(source, bank)
          let layer = report.layers[i]
          assert_eq(layer.name(), name)
          assert_layer(layer, expected)
        }
      }
    },
    max_success=3,
  )
}

///|
test "render with layers reports group let declarations and active-part layer density in text" {
  let bank = @bank.files()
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
  let r = rendered(source, bank, ending=LetRing(Seconds(0.5)), layers=true)
  assert_eq(r.layers.map(l => l.name()), ["kick", "hats", "beat", "keys"])
  let beat = r.layers[2]
  let keys = r.layers[3]
  assert_eq(beat.sections.length(), 2)
  assert_true(beat.level.onsets > 0)
  assert_eq(keys.sections[0].onsets, 0)
  assert_eq(keys.sections[1].onsets, 2)
  let text = r.to_lines(path="test.mini", wav=None).join("\n")
  assert_true(text.contains("RMS before the mix"))
  assert_true(text.contains("beat"))
  // keys plays 2 notes in p2 (1.0 s at 240 bpm) and is silent in p1 and tail:
  // text table should report its active-part 2.0 notes/s, not whole-song 2/2.5 = 0.8.
  let keys_line = text
    .split("\n")
    .filter(line => line.has_prefix("keys"))
    .collect()
  assert_eq(keys_line.length(), 1)
  assert_true(keys_line[0].contains("2.0"))
  let json = r.to_json(path="test.mini", wav=None)
  assert_true(json.stringify().contains("\"name\":\"beat\""))
  assert_true(json is { "warnings": Array([]), .. })
}

///|
test "layer warnings distinguish silent uses from unused lets and an audible tail" {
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
  let r = rendered(source, @bank.files(), cycles=1, layers=true)
  let ring = r.layers[0].sections[1]
  assert_eq(ring.onsets, 0)
  assert_true(ring.peak > SILENCE)
  assert_true(r.layers[1].sections[1].onsets > 0)
  assert_eq(r.layers[1].sections[1].peak, 0.0)
  assert_eq(r.layers[2].sections[1].onsets, 0)
  let text = r.to_lines(path="test.mini", wav=None).join("\n")
  assert_eq(text.split("\n").filter(l => l.has_prefix("warning:")).collect(), [
    "warning: layer 'muted' is silent in part 'quiet' (section 'b', repeat 1, 0.063 s)",
    "warning: layer 'rests' is silent in part 'quiet' (section 'b', repeat 1, 0.063 s)",
    "warning: layer 'alias' is silent in part 'quiet' (section 'b', repeat 1, 0.063 s)",
  ])
  let raw = r.to_json(path="test.mini", wav=None)
  guard raw is { "stats": stats, "warnings": Array(warnings), .. } else {
    fail("expected render warnings in JSON")
  }
  let encoded = r.encode_wav(target_peak=PeakTarget(-1.0))
  let report = r.to_json(
    path="test.mini",
    wav=Some(encoded.report_for("test.wav")),
  )
  guard report
    is {
      "stats": exported_stats,
      "warnings": Array(exported_warnings),
      "normalization": {
        "target_dbfs": Number(_, ..),
        "gain_db": Number(_, ..),
        "peak_dbfs": Number(_, ..),
        ..
      },
      ..
    } else {
    fail("expected raw diagnostics and separate normalization results")
  }
  assert_eq(exported_stats, stats)
  assert_eq(exported_warnings, warnings)
  assert_eq(warnings, [
    {
      "kind": "silent-layer",
      "layer": "muted",
      "part": "quiet",
      "section": "b",
      "part_id": "quiet",
      "repetition": 1,
      "from": 0.0625,
      "to": 0.125,
    },
    {
      "kind": "silent-layer",
      "layer": "rests",
      "part": "quiet",
      "section": "b",
      "part_id": "quiet",
      "repetition": 1,
      "from": 0.0625,
      "to": 0.125,
    },
    {
      "kind": "silent-layer",
      "layer": "alias",
      "part": "quiet",
      "section": "b",
      "part_id": "quiet",
      "repetition": 1,
      "from": 0.0625,
      "to": 0.125,
    },
  ])
}

///|
fn reported_part_keys(rows : Array[Json]) -> Array[(String, Double)] raise {
  rows.map(row => {
    guard row is { "part_id": String(id), "repetition": Number(n, ..), .. } else {
      fail("expected a part ID and repetition in every row")
    }
    (id, n)
  })
}

///|
test "the table and warnings use the same identity for otherwise identical parts" {
  let source =
    #|let muted = s("~");
    #|song(bpm(480), section("a", 1/4, muted),
    #|  part_id("left", "shared", "a", 0),
    #|  part_id("right", "shared", "a", 0)
    #|)
  let r = rendered(source, @bank.files(), layers=true)
  guard r.to_json(path="test.mini", wav=None)
    is { "sections": Array(sections), "warnings": Array(warnings), .. } else {
    fail("expected table rows and warnings in JSON")
  }
  let expected = [("left", 1.0), ("right", 1.0)]
  assert_eq(reported_part_keys(sections), expected)
  assert_eq(reported_part_keys(warnings), expected)
  let text = r.to_lines(path="test.mini", wav=None).join("\n")
  assert_true(text.contains("shared [left#1] a"))
  assert_true(text.contains("shared [right#1] a"))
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
  let r = rendered(
    source,
    @bank.files(),
    cycles=1,
    ending=LetRing(Seconds(0.05)),
    layers=true,
  )
  // The volume table still includes the overlapping part and the prior tail.
  let layer = r.layers[0]
  assert_eq(layer.sections[0], layer.sections[1])
  assert_true(layer.sections[1].peak > 1.0 / 32768.0)
  assert_true(layer.sections[2].peak > 1.0 / 32768.0)
  guard r.to_json(path="test.mini", wav=None)
    is { "sections": Array(sections), "warnings": Array(warnings), .. } else {
    fail("expected section statistics and isolated warnings")
  }
  assert_eq(reported_part_keys(sections), [
    ("playing", 1.0),
    ("muted-id", 1.0),
    ("tail", 1.0),
  ])
  assert_eq(warnings, [
    {
      "kind": "silent-layer",
      "layer": "hit",
      "part": "shared",
      "part_id": "muted-id",
      "section": "muted",
      "repetition": 1,
      "from": 0,
      "to": 0.125,
    },
    {
      "kind": "silent-layer",
      "layer": "hit",
      "part": "tail",
      "part_id": "tail",
      "section": "after",
      "repetition": 1,
      "from": 0.125,
      "to": 0.375,
    },
    {
      "kind": "silent-layer",
      "layer": "hit",
      "part": "shared",
      "part_id": "muted-id",
      "section": "muted",
      "repetition": 2,
      "from": 0.375,
      "to": 0.5,
    },
  ])
  let text = r.to_lines(path="test.mini", wav=None).join("\n")
  assert_true(text.contains("Part rows: first repetition only"))
  assert_true(
    text.contains(
      "part 'shared' (section 'muted', id 'muted-id', repeat 2, 0.375 s)",
    ),
  )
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
  let bank = @bank.files()
  let with_layers = rendered(source, bank, cycles=1, layers=true)
  assert_eq(with_layers.layers.map(layer => layer.name()), ["muted", "(rest)"])
  let plain = rendered(source, bank, cycles=1)
  guard with_layers.to_json(path="test.mini", wav=None)
    is { "warnings": Array(warnings), .. } else {
    fail("expected a warning for the muted layer")
  }
  assert_eq(warnings, [{ "kind": "silent-layer", "layer": "muted" }])
  assert_false(
    plain.to_lines(path="test.mini", wav=None).join("\n").contains("warning:"),
  )
  assert_true(
    plain.to_json(path="test.mini", wav=None) is { "warnings": Array([]), .. },
  )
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
  let bank = @bank.files()
  let mix = rendered(
    source +
    "\n" +
    arrangement.replace(old="BODY", new="stack(group, hit.fast(2).pan(1))"),
    bank,
    cycles=8,
    layers=true,
  )
  let reference = rendered(
    arrangement.replace(
      old="BODY",
      new="s(\"~ bd\").slow(2).gain(0.25).pan(-1)",
    ),
    bank,
    cycles=8,
  )
  guard mix.layers.iter().find_first(layer => layer.name() == "local")
    is Some(isolated) else {
    fail("expected local layer")
  }
  assert_eq(isolated.level.onsets, 3)
  assert_layer(isolated, reference)
}

///|
test "rendering a sample with .delay() adds stereo delay tail energy" {
  let bank = @bank.files()
  let dry = rendered(
    "s(\"ping\").slow(8)",
    bank,
    cycles=1,
    ending=LetRing(Seconds(1.0)),
  )
  let wet = rendered(
    "s(\"ping\").slow(8).delay(0.8)",
    bank,
    cycles=1,
    ending=LetRing(Seconds(1.0)),
  )
  assert_eq(dry.samples.length(), wet.samples.length())
  let mut diff_energy = 0.0
  for i in 0..<dry.samples.length() {
    let d = wet.samples[i].to_double() - dry.samples[i].to_double()
    diff_energy += d * d
  }
  assert_true(diff_energy > 0.01)
}

///|
test "top-level delay() declaration shapes shared stereo delay tail energy" {
  let bank = @bank.files()
  let short_dark = rendered(
    "delay(0.5, 0.5, 0.1, 0.85); s(\"ping\").slow(8).delay(0.8)",
    bank,
    cycles=1,
    ending=LetRing(Seconds(1.5)),
  )
  let long_bright = rendered(
    "delay(0.5, 0.5, 0.8, 0.1); s(\"ping\").slow(8).delay(0.8)",
    bank,
    cycles=1,
    ending=LetRing(Seconds(1.5)),
  )
  let mut energy_short = 0.0
  let mut energy_long = 0.0
  for i in 0..<short_dark.samples.length() {
    let a = short_dark.samples[i].to_double()
    let b = long_bright.samples[i].to_double()
    energy_short += a * a
    energy_long += b * b
  }
  assert_true(energy_long > energy_short * 1.15)
}

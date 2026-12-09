///|
fn rendered(
  text : String,
  bank : Map[String, Bytes],
  cycles? : Int32,
  tail_seconds~ : Double = 0.0,
  layers~ : Bool = false,
) -> @render.Rendering raise {
  let cycles = cycles.map(n => @render.Cycles(n))
  match
    @render.render(
      text,
      bank,
      cycles?,
      tail=@render.Tail(tail_seconds),
      layers~,
    ) {
    Rendered(rendering) => rendering
    Refused(refusal) => fail(refusal.message())
  }
}

///|
fn gen_bpm() -> @cqc.Generator[Int32] {
  @cqc.elements([96, 120, 150, 240, 480])
}

///|
fn gen_pattern() -> @cqc.Generator[String] {
  @cqc.elements([
    "s(\"bd hh sd hh\")", "note(\"60 [64 67]\").pan(\"-1 1\").room(0.5)", "chord(\"Dm7 G7\").s(\"pad\").release(0.5)",
    "note(\"C4 E4\").s(\"piano_c4\")", "s(\"hh*8\").degradeBy(0.4)",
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
      let r = rendered("bpm(\{bpm});\n\{pattern}", bank, cycles~, tail_seconds~) catch {
        _ => return false
      }
      let frames = cycles * 4 * 60 * @render.RATE / bpm +
        tenths * @render.RATE / 10
      r.stats.frames == frames &&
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
      short.samples[:] == long.samples[:short.samples.length()]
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
        tail_seconds=0.1,
      ) catch {
        _ => return false
      }
      let pcm : ReadOnlyArray[Float] = r.samples
      let wide = Array::makei(pcm.length(), i => pcm[i].to_double())
      let reference = @wav.encode(
        format=IeeeF32,
        sample_rate=@render.RATE,
        channels=2,
        samples=wide[:],
      ) catch {
        _ => return false
      }
      let bytes = r.wav() catch { _ => return false }
      let wav = @wav.decode(bytes) catch { _ => return false }
      bytes == reference &&
      wav.channels() == 2 &&
      wav.sample_rate() == @render.RATE &&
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
      let r = rendered(text, bank, tail_seconds=tenths.to_double() / 10.0) catch {
        _ => return false
      }
      let cycle = @render.RATE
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
      r.stats.frames == start + tenths * @render.RATE / 10 &&
      r.sections.fold(init=0, (n, s) => n + s.stats.onsets) == r.stats.onsets &&
      r.sections.all(s => {
        s.stats ==
        @render.Stats::of(
          r.samples[s.start * 2:s.end * 2],
          onsets=s.stats.onsets,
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
    let outcome = @render.render(
      text,
      bank,
      cycles=@render.Cycles(1),
      tail=@render.Tail(0.0),
    )
    let player = @check.player(
      sample_rate=@render.RATE,
      block_size=@render.BLOCK,
    )
    let verdict = @check.check(text, player)
    match (outcome, verdict) {
      (Refused(refused), Refused(checked)) => assert_eq(refused, checked)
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
      r.stats.onsets == n * cycles * per_event &&
      (r.stats.notes_per_second(@render.RATE) -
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
        bank.remove(recorded[missing].name())
      }
      let tail = @render.Tail(0.0) catch { _ => return false }
      let failure = try {
        @render.render(pattern, bank, tail~) |> ignore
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
test "prop: cycles are positive and a tail lasts its seconds up to an hour, rounded to frames" {
  let gen = @cqc.int_range(-3, 3, inclusive=false).zip(
    @cqc.int_range(-20, 36020, inclusive=false),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (count, tenths) = t
      let seconds = tenths.to_double() / 10.0
      let cycles = (Some(@render.Cycles(count)) catch { _ => None }) is Some(_)
      let tail = Some(@render.Tail(seconds)) catch { _ => None }
      cycles == (count > 0) &&
      (match tail {
        Some(tail) =>
          tenths >= 0 &&
          tenths <= 36000 &&
          tail.frames() == tenths.to_int64() * @render.RATE.to_int64() / 10L
        None => tenths < 0 || tenths > 36000
      })
    }),
    max_success=300,
  )
}

///|
test "prop: cycles that cut a song short keep only the parts begun, cut at the end" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_song().zip(@cqc.int_range(1, 4, inclusive=false)), t => {
      let ((text, expected), cycles) = t
      let r = rendered(text, bank, cycles~) catch { _ => return false }
      let cycle = @render.RATE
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
      r.stats.frames == end &&
      r.sections.map(s => (s.part, s.name, s.start, s.end)) == kept
    }),
    max_success=6,
  )
}

///|
test "regression: section end past Int32::max_value clamps in Int64 before truncation" {
  let bank = @bank.files()
  let r = rendered(
    "song(bpm(240), section(\"a\", 50000, s(\"bd\")), part(\"p\", \"a\"))",
    bank,
    cycles=1,
    tail_seconds=0.0,
  )
  let expected_frames = @render.RATE
  assert_eq(r.stats.frames, expected_frames)
  assert_eq(r.sections.length(), 1)
  assert_eq(r.sections[0].part, "p")
  assert_eq(r.sections[0].name, "a")
  assert_eq(r.sections[0].start, 0)
  assert_eq(r.sections[0].end, expected_frames)
  assert_eq(r.sections[0].stats, r.stats)
}

///|
test "regression: repeat song with section end past transport clamps instead of aborting" {
  let bank = @bank.files()
  let r = rendered(
    "song(bpm(240), section(\"a\", 200000000, s(\"bd\")), part(\"p\", \"a\")).repeat()",
    bank,
    cycles=1,
    tail_seconds=0.0,
  )
  let expected_frames = @render.RATE
  assert_eq(r.stats.frames, expected_frames)
  assert_eq(r.sections.length(), 1)
  assert_eq(r.sections[0].part, "p")
  assert_eq(r.sections[0].name, "a")
  assert_eq(r.sections[0].start, 0)
  assert_eq(r.sections[0].end, expected_frames)
  assert_eq(r.sections[0].stats, r.stats)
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
        assert_eq(report.samples[:], plain.samples[:])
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
          assert_eq(layer.name, name)
          @debug.assert_eq(layer.stats, expected.stats)
          @debug.assert_eq(layer.sections, expected.sections.map(s => s.stats))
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
  let r = rendered(source, bank, tail_seconds=0.5, layers=true)
  assert_eq(r.layers.map(l => l.name), ["kick", "hats", "beat", "keys"])
  let beat = r.layers[2]
  let keys = r.layers[3]
  assert_eq(beat.sections.length(), 2)
  assert_true(beat.stats.onsets > 0)
  assert_eq(keys.sections[0].onsets, 0)
  assert_eq(keys.sections[1].onsets, 2)
  let text = r.to_text(path="test.mini", out=None)
  assert_true(text.contains("RMS by layer"))
  assert_true(text.contains("beat"))
  // keys plays 2 notes in p2 (1.0 s at 240 bpm) and is silent in p1 and tail:
  // text table should report its active-part 2.0 notes/s, not whole-song 2/2.5 = 0.8.
  let keys_line = text
    .split("\n")
    .filter(line => line.has_prefix("keys"))
    .collect()
  assert_eq(keys_line.length(), 1)
  assert_true(keys_line[0].contains("2.0"))
  let json = r.to_json(path="test.mini", out=None).stringify()
  assert_true(json.contains("\"name\":\"beat\""))
}

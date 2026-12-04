///|
fn rendered(
  text : String,
  bank : Map[String, Bytes],
  cycles? : Int32,
  tail_seconds~ : Double = 0.0,
  layers~ : Bool = false,
) -> @render.Rendering raise {
  match @render.render(text, bank, cycles?, tail_seconds~, layers~) {
    Rendered(rendering) => rendering
    Refused(report) => fail(report.to_text(path="-"))
  }
}

///|
fn gen_bpm() -> @cqc.Generator[Int32] {
  @cqc.elements([60, 96, 100, 120, 150, 240])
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
    gen_pattern().zip(@cqc.int_range(1, 2).zip(@cqc.int_range(0, 3))),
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
    max_success=12,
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
    max_success=8,
  )
}

///|
test "prop: the WAV file decodes to the rendered samples at 32-bit float" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_pattern(), pattern => {
      let r = rendered(pattern, bank, cycles=1, tail_seconds=0.1) catch {
        _ => return false
      }
      let wav = @wav.decode(r.wav()) catch { _ => return false }
      wav.channels() == 2 &&
      wav.sample_rate() == @render.RATE &&
      wav.source_format() is IeeeF32 &&
      wav.samples().length() == r.samples.length() &&
      wav
      .samples()
      .iter()
      .zip(r.samples.iter())
      .all(p => p.0 == Float::from_double(p.1).to_double())
    }),
    max_success=5,
  )
}

///|
fn gen_song() -> @cqc.Generator[(String, Array[(String, Int32)])] {
  gen_pattern()
  .array_with_size(3)
  .flat_map(bodies => {
    @cqc.int_range(1, 3).flat_map(count => {
      @cqc.int_range(1, 2)
      .array_with_size(count)
      .map(lengths => {
        let sections = lengths.mapi((i, n) => ("s\{i}", n))
        let defs = sections
          .mapi((i, s) => "section(\"\{s.0}\",\{s.1},\{bodies[i]})")
          .join(",")
        let parts = sections
          .mapi((i, s) => "part(\"p\{i}\",\"\{s.0}\")")
          .join(",")
        ("song(bpm(120),\{defs},\{parts})", sections)
      })
    })
  })
}

///|
test "prop: a song's sections are its parts in order, tiling the song up to the tail" {
  let bank = @bank.files()
  @qc.quick_check(
    @qc.forall(gen_song().zip(@cqc.int_range(0, 2)), t => {
      let ((text, expected), tenths) = t
      let r = rendered(text, bank, tail_seconds=tenths.to_double() / 10.0) catch {
        _ => return false
      }
      let cycle = 2 * @render.RATE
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
      r.section_stats.length() == r.sections.length() &&
      r.section_stats.fold(init=0, (n, s) => n + s.onsets) == r.stats.onsets &&
      r.section_stats
      .mapi((i, s) => (i, s))
      .all(p => {
        p.1 ==
        @render.Stats::of(
          r.samples[r.sections[p.0].start * 2:r.sections[p.0].end * 2],
          onsets=p.1.onsets,
        )
      })
    }),
    max_success=10,
  )
}

///|
test "prop: a refused score is not rendered, and carries the check report" {
  let bank = @bank.files()
  let sources = ["note(\"c4 ?? e4\")", "bpm(5000);\ns(\"bd\")", "s(\"bd\""]
  @qc.quick_check(
    @qc.forall(@cqc.elements(sources), text => {
      let outcome = @render.render(
        text,
        bank,
        cycles=1,
        tail_seconds=0.0,
        layers=true,
      ) catch {
        _ => return false
      }
      let report = @check.check(text, sample_rate=@render.RATE, block_size=128) catch {
        _ => return false
      }
      outcome is Refused(refused) && refused == report
    }),
    max_success=10,
  )
}

///|
test "prop: onsets count every note played, each chord tone once" {
  let bank = @bank.files()
  let gen = @cqc.int_range(1, 8).zip(
    @cqc.int_range(1, 2).zip(@cqc.elements([false, true])),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (n, (cycles, as_chord)) = t
      let (text, per_event) = if as_chord {
        ("chord(\"Am7*\{n}\").s(\"pad\")", 4)
      } else {
        ("s(\"bd*\{n}\")", 1)
      }
      let r = rendered(text, bank, cycles~) catch { _ => return false }
      r.stats.onsets == n * cycles * per_event &&
      (r.stats.notes_per_second(@render.RATE) -
      (n * cycles * per_event).to_double() / (cycles * 2).to_double()).abs() <
      1.0e-9
    }),
    max_success=12,
  )
}

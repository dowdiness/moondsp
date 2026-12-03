///|
fn live(text : String) -> @check.Report raise @check.CheckError {
  @check.check(text, sample_rate=48000, block_size=128)
}

///|
fn layered_song() -> String {
  let parts = [ for i in 0..<96 => "part(\"p\{i}\",\"a\",0)" ].join(",")
  "song(section(\"a\",4,s(\"bd*256\")),\{parts})"
}

///|
fn seeds() -> Array[String] {
  [
    "s(\"bd sd\")",
    "note(\"60 [64 67]\").pan(\"0 1\").room(0.5)",
    "s(\"kalimba_cs5 ~ hh*4\").gain(0.5)",
    "song(bpm(90),section(\"a\",3/4,note(\"60\")),part(\"a1\",\"a\"))",
    "bpm(84);\nlet k = s(\"bd(3,8)\");\nstack(k, s(\"~ cp\"))",
    "bpm(100);\n$: note(\"G4 ~ Bb4 C5 ~ G5 F5 Eb5saw.range(500, 3200).slow(4)\")",
    "note(\"c4 ?? e4\")",
    "s(\"bd(3,8000)\")",
    "s(\"[[[[[[[[[[[[[[[[[[[[bd]]]]]]]]]]]]]]]]]]]]\")",
    layered_song(),
  ]
}

///|
fn gen_source() -> @cqc.Generator[String] {
  let seeds = seeds()
  let inserted = @cqc.elements([
    "(", ")", "[", "]", "<", ">", ",", "~", "*", "@", ".", " ", "\n", "\"", "0",
    "9", "a", "😀",
  ])
  @cqc.elements(seeds).flat_map(seed => {
    @cqc.int_range(0, seed.length()).flat_map(at => {
      @cqc.frequency([
        (1, @cqc.pure(seed)),
        (
          2,
          @cqc.pure("\{seed[:at]}\{seed[@cmp.minimum(at + 1, seed.length()):]}"),
        ),
        (2, inserted.map(c => "\{seed[:at]}\{c}\{seed[at:]}")),
      ])
    })
  })
}

///|
test "prop: the draft stage refuses exactly what the editor's draft refuses, with its problem" {
  let window = @scheduler.max_query_window_for(
    sample_rate=48000.0,
    block_size=128,
  ).unwrap()
  @qc.quick_check(
    @qc.forall(gen_source(), text => {
      let draft = Some(
        @mini.Draft(text).check_playback_within(window).diagnostic(),
      ) catch {
        _ => None
      }
      let report = Some(live(text)) catch { _ => None }
      match (draft, report.map(r => r.verdict)) {
        (None, None) => true
        (Some(None), Some(verdict)) => !(verdict is Refused(Draft, _))
        (Some(Some(diagnostic)), Some(Refused(Draft, problem))) =>
          match (diagnostic.problem(), problem) {
            (Mistake(at, message), Mistake(position, refused)) =>
              position.at == at && refused == message
            (OverLimit(limit), OverLimit(refused)) => refused == limit
            (Internal(message), Internal(refused)) => refused == message
            _ => false
          }
        _ => false
      }
    }),
    max_success=300,
  )
}

///|
test "prop: a format is refused or not whatever the score, and an accepted one is echoed" {
  let gen_format = @cqc.frequency([
    (3, @cqc.elements([44100, 48000, 96000, 8000, 22050])),
    (1, @cqc.int_range(-10, 200000)),
  ]).zip(
    @cqc.frequency([
      (3, @cqc.elements([1, 64, 128, 512, 65536])),
      (1, @cqc.int_range(-10, 70000)),
    ]),
  )
  let gen = gen_format.zip(@cqc.elements(seeds()).zip(@cqc.elements(seeds())))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let ((sample_rate, block_size), (a, b)) = t
      let at_format = text => {
        try {
          let report = @check.check(text, sample_rate~, block_size~)
          (
            true,
            report.sample_rate == sample_rate && report.block_size == block_size,
          )
        } catch {
          UnsupportedFormat(sample_rate=rate, block_size=block) =>
            (false, rate == sample_rate && block == block_size)
          UnreadableSource(_) => (false, false)
        }
      }
      let (first, second) = (at_format(a), at_format(b))
      first.0 == second.0 && first.1 && second.1
    }),
    max_success=150,
  )
}

///|
fn thousandths(n : Int32) -> String {
  let sign = if n < 0 { "-" } else { "" }
  let fraction = (n.abs() % 1000 + 1000).to_string()
  "\{sign}\{n.abs() / 1000}.\{fraction[1:]}"
}

///|
test "prop: a tempo is accepted exactly within 0.001..1000 BPM, as a song or a pattern" {
  let bodies = ["s(\"bd sd\")", "note(\"60 [64 67]\")", "s(\"kalimba_cs5*2\")"]
  let gen = @cqc.frequency([
    (3, @cqc.int_range(1, 1000000)),
    (1, @cqc.int_range(1000001, 2000000)),
    (1, @cqc.elements([-1000, 0, 1, 999999, 1000000, 1000001])),
  ]).zip(@cqc.elements(bodies).zip(@cqc.elements([false, true])))
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (n, (body, as_song)) = t
      let content = if as_song {
        "song(section(\"a\",1,\{body}),part(\"p\",\"a\"))"
      } else {
        body
      }
      let verdict = live("bpm(\{thousandths(n)});\n\{content}").verdict catch {
          _ => return false
        }
      match verdict {
        Accepted(kind~, bpm~) =>
          n >= 1 &&
          n <= 1000000 &&
          bpm == n.to_double() / 1000.0 &&
          (kind is Song) == as_song
        Refused(Compile, Tempo(_)) => n > 1000000
        Refused(Draft, Mistake(_)) => n <= 0
        _ => false
      }
    }),
    max_success=200,
  )
}

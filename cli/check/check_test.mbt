///|
fn live(text : String) -> @check.Verdict raise {
  @check.check(text, @check.player(sample_rate=48000, block_size=128))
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
    sample_rate=@transport.SampleRate(48000.0),
    frames=@transport.BlockFrames(128),
  )
  @qc.quick_check(
    @qc.forall(gen_source(), text => {
      let draft = Some(
        match @mini.Draft(text).check_playback_within(window) {
          Ok(_) => None
          Err(diagnostic) => Some(diagnostic)
        },
      ) catch {
        _ => None
      }
      let verdict = Some(live(text)) catch { _ => None }
      match (draft, verdict) {
        (None, None) => true
        (Some(None), Some(verdict)) => !(verdict is Refused(Unready(_)))
        (Some(Some(diagnostic)), Some(Refused(Unready(problem)))) =>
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
test "prop: a format is refused naming its rate and block size, or plays blocks of that size" {
  let gen = @cqc.frequency([
    (3, @cqc.elements([44100, 48000, 96000, 8000, 22050])),
    (1, @cqc.int_range(-10, 200000)),
  ]).zip(
    @cqc.frequency([
      (3, @cqc.elements([1, 64, 128, 512, 65536])),
      (1, @cqc.int_range(-10, 70000)),
    ]),
  )
  @qc.quick_check(
    @qc.forall(gen, t => {
      let (sample_rate, block_size) = t
      try
        @check.player(sample_rate~, block_size~).block_size() == block_size
      catch {
        UnsupportedFormat(sample_rate=rate, block_size=block) =>
          rate == sample_rate && block == block_size
      }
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
      let verdict = live("bpm(\{thousandths(n)});\n\{content}") catch {
        _ => return false
      }
      match verdict {
        Accepted(cue, ..) =>
          n >= 1 &&
          n <= 1000000 &&
          cue.score().bpm() == n.to_double() / 1000.0 &&
          (cue.score().kind() is Song) == as_song
        Refused(OffTempo(_)) => n > 1000000
        Refused(Unready(Mistake(_))) => n <= 0
        _ => false
      }
    }),
    max_success=200,
  )
}

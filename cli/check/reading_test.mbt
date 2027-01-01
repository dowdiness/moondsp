///|
/// What a score plays, for `@score.ScoreVM` and for `@score.ScoreReader`. None if it cannot be
/// read on its own, as a score with sounds of its own that stand after a phrase.
fn readers(
  text : String,
  samples : ArrayView[@sample_files.Entry],
) -> (@score.ScoreProgram, @score.ScoreReader)? {
  let bank = @presets.standard()
  Some(
    {
      let catalog = @check.add_samples(bank.catalog(), samples)
      let { score, sounds, .. } = @text.read(text, bank, catalog)
      let input = @mini.PlaybackInput::text(score, catalog=sounds.catalog())
      (input.compile_program(), input.reader())
    },
  ) catch {
    _ => None
  }
}

///|
/// How many windows of this score were compared, and how many events.
fn compare_readers(
  place : String,
  text : String,
  samples~ : ArrayView[@sample_files.Entry] = [],
) -> (Int32, Int32) raise {
  guard readers(text, samples) is Some((program, reader)) else { return (0, 0) }
  let vm = @score.ScoreVM()
  let mut events = 0
  let windows = [(0L, 1L, 8L, 1L), (37L, 5L, 97L, 7L), (-7L, 3L, 1L, 2L)]
  for window in windows {
    let (a, b, c, d) = window
    let during = @time.Span(@time.Rational(a, b), @time.Rational(c, d))
    let old = vm.events(program, during~)
    let new = reader.events(during~)
    assert_eq(new.length(), old.length(), msg=place)
    for i, event in new {
      // `ScoreVM` counts the controls of the whole score in one order.
      let sorted = (event : @score.EvaluatedEvent) => {
        event.bound_controls.sort_by_key(key => key.encode())
        event
      }
      @debug.assert_eq(sorted(event), sorted(old[i]))
    }
    events += new.length()
  }
  (windows.length(), events)
}

///|
async test "the examples play the same events for both readers of a score" {
  let mut compared = 0
  let mut events = 0
  let left_out = []
  let scores = []
  @fs.walk(
    "../examples",
    (dir, names) => {
      for name in names {
        if name.has_suffix(".mini") {
          scores.push((dir, name))
        }
      }
    },
    exclude=name => name is ("node_modules" | "_build"),
  )
  for score in scores {
    let (dir, name) = score
    let manifest = "\{dir}/samples.json"
    let samples = if @fs.exists(manifest) {
      @sample_files.parse_manifest(@fs.read_binary(manifest))
    } else {
      []
    }
    let path = "\{dir}/\{name}"
    let (windows, heard) = compare_readers(
      path,
      @fs.read_text(path),
      samples=samples[:],
    )
    if windows == 0 {
      left_out.push(path)
    } else {
      compared += 1
    }
    events += heard
  }
  // Its recording is made by a script.
  inspect(
    "\{scores.length()} \{compared} \{events} \{left_out.join(" ")}",
    content=(
      #|24 23 5112 ../examples/stereo-samples/song.mini
    ),
  )
}

///|
async test "the scores of the guides play the same events for both readers" {
  let mut shown = 0
  let mut compared = 0
  let mut events = 0
  for path in [REFERENCE, COOKBOOK, SOUNDS] {
    for score in shown_scores(path, @fs.read_text(path)) {
      let (at, text) = score
      let (windows, heard) = compare_readers("\{path}:\{at}", text)
      shown += 1
      if windows > 0 {
        compared += 1
      }
      events += heard
    }
  }
  inspect(
    "\{shown} \{compared} \{events}",
    content=(
      #|72 72 7577
    ),
  )
}

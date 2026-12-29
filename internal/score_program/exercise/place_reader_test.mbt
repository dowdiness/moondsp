///|
/// What a score says to its effects at each moment, without any sound, the most reads
/// that a moment took, and how many were counted for them when the score was admitted.
fn follow_places(
  text : String,
  moments : Array[(Int64, Int64)],
) -> (String, Int32, Double) raise {
  let effect = (name, inputs : Array[String]) => {
    let inputs = inputs.map(name => @sound.EffectInput::{
      name,
      is_needed: false,
    })
    @sound.Effect(name, inputs~, refusal=None)
  }
  let catalog = @sound.Catalog::standard()
    .add_effect(effect("echo", ["time", "level"]))
    .add_effect(effect("dull", []))
  let pools = ReadOnlyArray::from_array(
    Array::make(
      1 + @sound.standard_instruments.length(),
      @compiled.PoolProfile(
        keys=@control.Control::all(),
        max_voices=1,
        has_body=false,
      ),
    ),
  )
  let window = @pattern.QueryWindow::from_span(@time.Rational(2L, 45L)).unwrap()
  let (output, _, spendings) = @mini.PreparedScore::from_input(
    @mini.PlaybackInput::text(text, catalog~),
  ).compile(@compiled.Request(window~, hz=48000, pools~))
  let (program, _, { written, sections, }) = @compiled.unpack(output)
  let clock = @transport.Clock::at_start(
    @transport.Tempo(120.0),
    @transport.SampleRate(48000.0),
  )
  let run = @core.performance(clock, @transport.BlockFrames(128))
  @core.restart(run, program)
  let bus = @read.bus_reader()
  let reader = @read.place_reader(bus)
  let controls = @control.Control::all()
  let place_said = FixedArray::make(
    controls.length(),
    @control.ControlValue::absent(),
  )
  let number = (value : @control.ControlValue) => {
    match value.get() {
      Some(value) => "\{(value * 1000.0).round() / 1000.0}"
      None => "~"
    }
  }
  let lines = []
  let mut most = 0
  for moment in moments {
    let before = @build.visits(bus)
    let (n, d) = moment
    let said = []
    @read.read_at(reader, run, clock.ticks_per_cycle() * n / d)
    while true {
      let part = @read.next_part(reader)
      guard part >= 0 else { break }
      for i, place in written {
        guard place.section == sections[part] else { continue }
        let way = @read.find_way(reader, place.ways)
        guard way != 0 else {
          said.push("\{i} -")
          continue
        }
        let words = []
        for op in place.readers {
          if op != 0 {
            words.push(number(@read.place_value(reader, way, op)))
          }
        }
        @read.read_place_controls(reader, way, place_said)
        for ci, key in controls {
          if !place_said[ci].is_absent() {
            words.push("\{key.name()} \{number(place_said[ci])}")
          }
        }
        said.push("\{i} \{words.join(" ")}".trim_end().to_owned())
      }
    }
    lines.push("\{n}/\{d}: \{said.join(", ")}")
    most = most.max(@build.visits(bus) - before)
  }
  let reads = spendings
    .iter()
    .find_first(spending => spending.budget is BlockReads)
    .unwrap()
    .explain()
  let mut counted = 0.0
  for share in reads.heaviest {
    if share is { source: SoundAfter(_), usage: Measured(reads), } {
      counted += reads
    }
  }
  (lines.join("\n"), most, counted)
}

///|
fn read_places(text : String, moments : Array[(Int64, Int64)]) -> String raise {
  let (said, _, _) = follow_places(text, moments)
  said
}

///|
test "effects never read more than was counted for them" {
  let x = "note(\"60 [62,64]\")"
  let moments = Array::makei(6 * 32, i => (i.to_int64(), 32L))
  let reads = [
    "\{x}.echo(0.3)",
    "\{x}.echo(\"0.3 0.1 0.2 0.4 0.5\").gain(\"1 [0.2 0.5]\")",
    "\{x}.echo(sine).lpf(sine.range(200, 900)).pan(\"0 1\").gain(sine)",
    "\{x}.echo(\"0.3 0.1\").every(2, fast(2)).every(3, gain(\"0.2 0.4\"))",
    "\{x}.every(2, echo(0.3)).gain(0.5)",
    "\{x}.echo(\"0.3 0.1\").off(1/4, gain(0.2).echo(\"1 2\"))",
    "\{x}.echo(\"0.3 0.1\").jux(rev().gain(0.3)).gain(0.5)",
    "\{x}.echo(0.3).echo(\"0.1 0.2\").fast(2).rev().iter(4).late(1/8)",
    "song(section(\"a\", 1, \{x}.echo(\"0.3 0.1\").fadeIn(1)), section(\"b\", 1, \{x}.echo(sine).fadeOut(1)), part(\"1\", \"a\"), part(\"2\", \"b\")).repeat()",
  ].map(text => {
    let (_, most, counted) = follow_places(text, moments)
    guard most.to_double() <= counted else {
      fail("\{text}: \{most} of \{counted}")
    }
    "\{most}/\{counted}"
  })
  inspect(
    reads.join(" "),
    content=(
      #|0/1 6/14 8/14 19/52 2/4 13/23 11/22 15/19 4/14
    ),
  )
}

///|
test "an effect reads its values and what is about the whole, up to the next effect" {
  inspect(
    read_places(
      "note(\"60\").gain(0.9).echo(\"0.3 0.1\").gain(\"1 0.2\").decay(0.1).gain(0.5).dull().pan(\"-1 1\").fast(2)",
      [(0L, 1L), (1L, 4L), (1L, 2L), (7L, 8L)],
    ),
    content=(
      #|0/1: 0 pan -1, 1 0.3 gain 0.5
      #|1/4: 0 pan 1, 1 0.1 gain 0.1
      #|1/2: 0 pan -1, 1 0.3 gain 0.5
      #|7/8: 0 pan 1, 1 0.1 gain 0.1
    ),
  )
}

///|
test "the branch that plays counts, the original before its copy, and nobody is no value" {
  let moments = [(0L, 1L), (1L, 1L), (3L, 2L)]
  let read = text => read_places(text, moments)
  inspect(
    [
      "note(\"60\").echo(0.3).every(2, gain(0.2))", "note(\"60\").echo(\"0.3 0.1\").every(2, fast(2))",
      "note(\"60\").every(2, echo(0.3)).gain(0.5)", "note(\"60\").echo(\"0.3 0.1\").off(1/4, transpose(7))",
      "note(\"60\").echo(\"0.3 0.1\").superimpose(late(1/2))", "note(\"60\").echo(\"0.3 0.1\").superimpose(gain(0.2))",
      "note(\"60\").echo(0.3).jux(rev())", "note(\"60\").echo(0.3).pan(0.5).jux(rev()).gain(0.5)",
      "note(\"60\").echo(0.3, \"0.5 ~\")",
    ]
    .map(read)
    .join("\n\n"),
    content=(
      #|0/1: 0 gain 0.2
      #|1/1: 0
      #|3/2: 0
      #|
      #|0/1: 0 0.3
      #|1/1: 0 0.3
      #|3/2: 0 0.1
      #|
      #|0/1: 0 gain 0.5
      #|1/1: 0 -
      #|3/2: 0 -
      #|
      #|0/1: 0 0.3
      #|1/1: 0 0.3
      #|3/2: 0 0.1
      #|
      #|0/1: 0 0.3
      #|1/1: 0 0.3
      #|3/2: 0 0.1
      #|
      #|0/1: 0 0.3 gain 0.2, 1 0.3
      #|1/1: 0 0.3 gain 0.2, 1 0.3
      #|3/2: 0 0.1 gain 0.2, 1 0.1
      #|
      #|0/1: 0 pan 1, 1 pan -1
      #|1/1: 0 pan 1, 1 pan -1
      #|3/2: 0 pan 1, 1 pan -1
      #|
      #|0/1: 0 gain 0.5 pan 1, 1 gain 0.5 pan -1
      #|1/1: 0 gain 0.5 pan 1, 1 gain 0.5 pan -1
      #|3/2: 0 gain 0.5 pan 1, 1 gain 0.5 pan -1
      #|
      #|0/1: 0 0.5
      #|1/1: 0 0.5
      #|3/2: 0 ~
    ),
  )
}

///|
test "sections speak to their own effects, on their own clock, in every repeat" {
  // The song is 3 cycles long, and `b` begins at 2.
  inspect(
    read_places(
      "song(section(\"a\", 2, note(\"60\").echo(\"0.3 0.1\").fadeIn(2)), section(\"b\", 1, note(\"62\").echo(saw)), part(\"1\", \"a\"), part(\"2\", \"b\")).repeat()",
      [(0L, 1L), (1L, 4L), (1L, 1L), (5L, 2L), (13L, 4L), (4L, 1L)],
    ),
    content=(
      #|0/1: 0 0.3 gain 0
      #|1/4: 0 0.3 gain 0.125
      #|1/1: 0 0.3 gain 0.5
      #|5/2: 1 0.5
      #|13/4: 0 0.3 gain 0.125
      #|4/1: 0 0.3 gain 0.5
    ),
  )
  // Nobody speaks after the end.
  inspect(
    read_places(
      "song(section(\"a\", 1, note(\"60\").echo(0.3).gain(0.5)), part(\"1\", \"a\"))",
      [(0L, 1L), (99L, 100L), (1L, 1L)],
    ),
    content=(
      #|0/1: 0 gain 0.5
      #|99/100: 0 gain 0.5
      #|1/1: 
    ),
  )
}

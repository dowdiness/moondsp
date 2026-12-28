///|
/// What a score says to its effects at a moment, without any sound.
fn read_places(text : String, moments : Array[(Int64, Int64)]) -> String raise {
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
  let (output, _, _) = @mini.PreparedScore::from_input(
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
  let cursor = @read.control_cursor(bus)
  let reader = @read.place_reader(cursor)
  let number = (value : @control.ControlValue) => {
    match value.get() {
      Some(value) => "\{(value * 1000.0).round() / 1000.0}"
      None => "~"
    }
  }
  let lines = []
  for moment in moments {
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
        @read.begin_way(reader, way)
        while @read.next_control(cursor) {
          let key = @control.Control::all()[@read.control_key_code(cursor)]
          words.push("\{key.name()} \{number(@read.control_value(cursor))}")
        }
        said.push("\{i} \{words.join(" ")}".trim_end().to_owned())
      }
    }
    lines.push("\{n}/\{d}: \{said.join(", ")}")
  }
  lines.join("\n")
}

///|
test "an effect reads its values and what is about the whole, up to the next effect" {
  inspect(
    read_places(
      "note(\"60\").gain(0.9).echo(\"0.3 0.1\").gain(\"1 0.2\").decay(0.1).gain(0.5).dull().pan(\"-1 1\").fast(2)",
      [(0L, 1L), (1L, 4L), (1L, 2L), (7L, 8L)],
    ),
    content=(
      #|0/1: 0 pan -1, 1 0.3 gain 1 gain 0.5
      #|1/4: 0 pan 1, 1 0.1 gain 0.2 gain 0.5
      #|1/2: 0 pan -1, 1 0.3 gain 1 gain 0.5
      #|7/8: 0 pan 1, 1 0.1 gain 0.2 gain 0.5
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
      #|0/1: 0 pan 1 gain 0.5, 1 pan -1 gain 0.5
      #|1/1: 0 pan 1 gain 0.5, 1 pan -1 gain 0.5
      #|3/2: 0 pan 1 gain 0.5, 1 pan -1 gain 0.5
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

///|
/// A timed note event exported from a headless score without any synth, DSP,
/// player, scheduler, mini, or mutable transport dependency.
#derive(Eq, Debug)
pub struct TimedNote {
  frame : Int64
  sound : String
  midi : Int32
  gain : Double
  pan : Double
}

///|
/// Build a two-voice musical phrase using only the shared `palette`, `pitch`,
/// `control`, `time`, and `score` packages.
pub fn sample_phrase() -> @score.Pattern raise {
  let c4 = @pitch.MidiNote::parse("C4").unwrap().number.to_double()
  let e4 = @pitch.MidiNote::parse("E4").unwrap().number.to_double()
  let g4 = @pitch.MidiNote::parse("G4").unwrap().number.to_double()

  let bass = @score.Pattern::play(@palette.bass)
    .gain(0.8)
    .pan(-0.2)
  let lead = @score.Pattern::sequence([
      @score.Pattern::play(@palette.pluck, pitch=c4),
      @score.Pattern::rest(),
      @score.Pattern::play(@palette.pluck, pitch=e4),
      @score.Pattern::play(@palette.pluck, pitch=g4),
    ])
    .gain(@score.ControlPattern::steps([0.5, 1.0]))
    .pan(0.25)

  @score.Pattern::stack([bass, lead])
}

///|
/// Export timed note events over `[0, cycles)` at `bpm` and `sample_rate_hz`,
/// using pure `@meter.TickGrid` projection (no mutable transport clock).
pub fn export_phrase(
  bpm~ : Double,
  sample_rate_hz~ : Double,
  cycles~ : Int32,
) -> Array[TimedNote] raise {
  let tempo = @meter.Tempo(bpm)
  let rate = @meter.SampleRate(sample_rate_hz)
  let grid = @meter.TickGrid(rate)
  let program = sample_phrase().compile()
  let vm = @score.ScoreVM()
  let window = @time.Span(
    @time.Rational::zero(),
    @time.Rational::from_int(cycles),
  )
  let events = vm.events(program, during=window)
  let out : Array[TimedNote] = []
  for ev in events {
    let tick = grid.endpoint_tick(
      ev.whole.start.numerator,
      ev.whole.start.denominator,
    )
    let frame = if tick >= 0L { tempo.frames_for_ticks(tick) } else { 0L }
    let gain = ev.value.controls.get(@control.Gain).unwrap_or(1.0)
    let pan = ev.value.controls.get(@control.Pan).unwrap_or(0.0)
    out.push({
      frame,
      sound: ev.value.note.sound.name(),
      midi: ev.value.note.pitch.round().to_int(),
      gain,
      pan,
    })
  }
  out
}

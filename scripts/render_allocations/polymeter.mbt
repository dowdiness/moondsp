///|
/// The host resets the WasmGC counters between setup and playback.
/// Keep optional doubles boxed once, just as a caller on the audio thread must.
priv struct DrumLoop {
  clock : @transport.Clock
  track : @transport.Track[Double]
  steps : @transport.Steps[Double]
  fill : @transport.Cue[Double]
  sixteenths : @transport.StepRate
  triplets : @transport.StepRate
  dotted_eighths : @transport.StepRate
  straight : @transport.Timing
  swung : @transport.Timing
  pushed : @transport.Timing
  frames : @transport.BlockFrames
  hits : Array[Double?]
  mut boundaries : Int32
}

///|
let drums : Ref[DrumLoop?] = Ref(None)

///|
#export_name("start_loop")
pub fn start_loop(max_steps : Int32) -> Unit {
  let sixteenths = try! @transport.StepRate(steps=16)
  let pattern = [Some(2.5), None, Some(5.0), None, Some(7.5), None, None]
  let steps = try! @transport.Steps(pattern[:], sixteenths, max_steps~)
  let tempo = try! @transport.Tempo(1000.0)
  let sample_rate = try! @transport.SampleRate(48000.0)
  let clock = @transport.Clock::at_start(tempo, sample_rate)
  let track = @transport.Track(steps, clock)
  let fill = try! @transport.Steps::over(
    [pattern[2], None, pattern[4]],
    cycles=1,
  )
  drums.val = Some({
    clock,
    track,
    fill: track.cue(fill),
    steps,
    sixteenths,
    triplets: try! @transport.StepRate(steps=12),
    dotted_eighths: try! @transport.StepRate(steps=16, cycles=3),
    straight: @transport.Timing::straight(),
    swung: try! @transport.Timing(swing=1.0 / 3.0, delay=0.04),
    pushed: try! @transport.Timing(swing=-0.25, delay=-0.05),
    frames: frames(),
    hits: pattern,
    boundaries: 0,
  })
  clock.start()
}

///|
let display : Ref[@transport.LoopView[Double]?] = Ref(None)

///|
/// Measure the optional display separately from a playback-only track.
#export_name("attach_display")
pub fn attach_display() -> Unit {
  guard drums.val is Some(band) else { panic() }
  display.val = Some(@transport.LoopView(band.steps))
}

///|
#export_name("read_display")
pub fn read_display(block : Int32) -> Int32 {
  guard display.val is Some(view) else { panic() }
  let visible = view.read()
  let hit = visible[block % visible.length()]
  visible.length() + hit.unwrap_or(0.0).to_int()
}

///|
/// Both accepted and rejected edits must be allocation-free. A fill leaves
/// the main pattern idle long enough for all its slots to change.
#export_name("edit_loop")
pub fn edit_loop(block : Int32) -> Int32 {
  guard drums.val is Some(band) else { panic() }
  let steps = band.steps
  let length = block % (steps.max_steps() + 3) - 1
  let status = match steps.set_loop_length(length) {
    Accepted => {
      let rate = match block % 3 {
        0 => band.sixteenths
        1 => band.triplets
        _ => band.dotted_eighths
      }
      steps.set_step_rate(rate)
      0
    }
    TooShort => 1
    TooLong => 2
  }
  let index = block % steps.length()
  steps[index] = band.hits[block % band.hits.length()]
  match block % 64 {
    31 => band.fill.play()
    0 => band.track.main.play()
    _ => ()
  }
  let timing = match block % 3 {
    0 => band.straight
    1 => band.swung
    _ => band.pushed
  }
  band.track.set_timing(timing)
  guard band.clock.begin_block(band.frames) is Completed else { panic() }
  guard band.track.begin_block() is Ready else { panic() }
  let head = band.track.playhead
  status +
  steps.length() +
  steps[index].unwrap_or(0.0).to_int() +
  head.index() +
  head.length() +
  head.step_rate().steps +
  head.payload().unwrap_or(0.0).to_int()
}

///|
fn step_checksum(index : Int32, offset : Int32, hit : Double?) -> Double {
  (1 + offset + 128 * index).to_double() + hit.unwrap_or(0.0) * 4096.0
}

///|
/// Run both readers over identical edits in separate instances.
#export_name("read_loop")
pub fn read_loop(borrow : Int32) -> Double {
  guard drums.val is Some(band) else { panic() }
  let mut sum = 0.0
  if borrow == 1 {
    while band.track.borrow_next_step() is Some(step) {
      band.boundaries += 1
      sum += step_checksum(step.index, step.offset, step.payload)
    }
  } else {
    while band.track.next_step() is Step(index~, offset~, payload~) {
      band.boundaries += 1
      sum += step_checksum(index, offset, payload)
    }
  }
  sum
}

///|
#export_name("loop_boundaries")
pub fn loop_boundaries() -> Int32 {
  guard drums.val is Some(band) else { panic() }
  band.boundaries
}

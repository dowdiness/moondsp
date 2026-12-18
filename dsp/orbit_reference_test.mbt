// #394. An amplitude-only ring using the #672 CellClock for all three voices.
// Voice indices 0, 1 and 2 denote bass, metal and drum respectively.

///|
#derive(Debug)
priv enum OrbitWiring {
  Ring
  NoReturn
  Uncoupled
}

///|
/// One clock, its held control and its unfinished window. The parallel
/// arrays are test traces, indexed by absolute frame even across Reset.
priv struct OrbitVoice {
  clock : CellClock
  base : Double
  gain : Double
  mut rate : Double
  mut sum : Double
  rates : FixedArray[Double]
  bumps : FixedArray[Double]
  phases : FixedArray[Double]
  dry : FixedArray[Float]
  hits : FixedArray[Bool]
}

///|
fn OrbitVoice::OrbitVoice(
  frames : Int32,
  base : Double,
  gain : Double,
) -> OrbitVoice {
  {
    clock: CellClock(),
    base,
    gain,
    rate: base,
    sum: 0.0,
    rates: FixedArray::make(frames, @double.not_a_number),
    bumps: FixedArray::make(frames, @double.not_a_number),
    phases: FixedArray::make(frames, @double.not_a_number),
    dry: FixedArray::make(frames, @float.not_a_number),
    hits: FixedArray::make(frames, false),
  }
}

///|
/// Keep the arguments to the advance distinct from its resulting phase.
/// The old phase supplies the sample and the first read of a new cell.
fn OrbitVoice::advance(self : OrbitVoice, n : Int32) -> Unit {
  let previous = self.clock.cell
  let rate = self.rate
  self.rates[n] = rate
  self.bumps[n] = self.clock.bump
  self.dry[n] = self.clock.tick(rate)
  self.phases[n] = self.clock.q
  self.hits[n] = self.clock.cell != previous
}

///|
priv struct OrbitTake {
  voices : FixedArray[OrbitVoice]
  mut filled : Int32
  mut frame : Int32
  events : Array[(Int32, ClockOp)]
  applied_frames : FixedArray[Int32]
  applied_ops : FixedArray[ClockOp]
  mut applied : Int32
  order : FixedArray[Int32]
  muted : Bool
  monitor : FixedArray[Float]
  recording : FixedArray[Float]
}

///|
fn OrbitTake::OrbitTake(
  frames : Int32,
  events : Array[(Int32, ClockOp)],
  wiring~ : OrbitWiring = Ring,
  reverse~ : Bool = false,
  muted~ : Bool = false,
  record~ : Bool = false,
) -> OrbitTake {
  let g = if wiring is Uncoupled { 0.0 } else { 1.0 }
  let back = if wiring is Ring { 1.0 } else { 0.0 }
  {
    voices: [
      OrbitVoice(frames, 8.0, back),
      OrbitVoice(frames, 9.0, g),
      OrbitVoice(frames, 7.0, g),
    ],
    filled: 0,
    frame: 0,
    events,
    applied_frames: FixedArray::make(events.length(), -1),
    applied_ops: FixedArray::make(events.length(), Reset),
    applied: 0,
    order: if reverse {
      [2, 1, 0]
    } else {
      [0, 1, 2]
    },
    muted,
    monitor: FixedArray::make(frames, @float.not_a_number),
    recording: FixedArray::make(
      if record {
        frames
      } else {
        0
      },
      @float.not_a_number,
    ),
  }
}

///|
fn OrbitTake::log(self : OrbitTake, n : Int32, op : ClockOp) -> Unit {
  self.applied_frames[self.applied] = n
  self.applied_ops[self.applied] = op
  self.applied += 1
}

///|
/// Oracle only. Re-read the trace in time order instead of maintaining a
/// running sum. A reset can move the origin off the global 48-frame grid.
fn orbit_level(voice : OrbitVoice, start : Int32, end : Int32) -> Double {
  let mut sum = 0.0
  for n in start..<end {
    sum += voice.dry[n].to_double().abs()
  }
  sum
}

///|
fn reference_orbit(
  frames : Int32,
  events : Array[(Int32, ClockOp)],
  wiring : OrbitWiring,
) -> OrbitTake {
  let take = OrbitTake(frames, events, wiring~)
  let bass = take.voices[0]
  let metal = take.voices[1]
  let drum = take.voices[2]
  let mut start = 0
  for n in 0..<frames {
    for (at, op) in events {
      if at == n {
        match op {
          Push => bass.clock.apply(Push)
          Reset => {
            for voice in take.voices {
              voice.clock.apply(Reset)
              voice.rate = voice.base
            }
            start = n
          }
        }
        take.log(n, op)
      }
    }
    bass.advance(n)
    metal.advance(n)
    drum.advance(n)
    take.monitor[n] = metal.dry[n]
    if n + 1 == start + 48 {
      let b = orbit_level(bass, start, n + 1) / 48.0
      let m = orbit_level(metal, start, n + 1) / 48.0
      let d = orbit_level(drum, start, n + 1) / 48.0
      // Spell out each edge independently of the block path's gain table.
      if wiring is Ring {
        bass.rate = 8.0 + d
      }
      if wiring is (Ring | NoReturn) {
        metal.rate = 9.0 + b
        drum.rate = 7.0 + m
      }
      start = n + 1
    }
  }
  take.frame = frames
  take.filled = frames - start
  for voice in take.voices {
    voice.sum = orbit_level(voice, start, frames)
  }
  take
}

///|
/// Block implementation. The voice order can be reversed throughout.
/// Only the metal monitor is subject to muting.
fn OrbitTake::step(self : OrbitTake) -> Unit {
  let n = self.frame
  for i in self.order {
    self.voices[i].advance(n)
  }
  let metal = self.voices[1].dry[n]
  self.monitor[n] = if self.muted { 0.0F } else { metal }
  if self.recording.length() != 0 {
    self.recording[n] = metal
  }
  for i in self.order {
    let voice = self.voices[i]
    voice.sum += voice.dry[n].to_double().abs()
  }
  self.frame += 1
  self.filled += 1
  if self.filled == 48 {
    // All three sums remain frozen until every next rate is committed.
    for i in self.order {
      let voice = self.voices[i]
      let source = self.voices[(i + 2) % 3]
      voice.rate = voice.base + voice.gain * (source.sum / 48.0)
    }
    for voice in self.voices {
      voice.sum = 0.0
    }
    self.filled = 0
  }
}

///|
/// Consume the ordered operations in [frame, end). The log cursor belongs
/// to the take, so resetting the instrument cannot replay an operation.
fn OrbitTake::block(self : OrbitTake, end : Int32) -> Unit {
  while self.applied < self.events.length() {
    let (at, op) = self.events[self.applied]
    if at >= end {
      break
    }
    while self.frame < at {
      self.step()
    }
    match op {
      Push => self.voices[0].clock.apply(Push)
      Reset => {
        for voice in self.voices {
          voice.clock.apply(Reset)
          voice.sum = 0.0
          voice.rate = voice.base
        }
        self.filled = 0
      }
    }
    self.log(self.frame, op)
  }
  while self.frame < end {
    self.step()
  }
}

///|
fn render_orbit(take : OrbitTake, sizes : Array[Int32]) -> Unit raise {
  guard sizes.all(n => n >= 0) && sizes.any(n => n > 0) else {
    fail("expected nonnegative block sizes with forward progress")
  }
  let mut earliest = 0
  for (at, _) in take.events {
    guard at >= earliest else {
      fail("expected event >= \{earliest}, got \{at}")
    }
    earliest = at
  }
  let frames = take.monitor.length()
  for i = 0; take.frame < frames; i = (i + 1) % sizes.length() {
    take.block((take.frame + sizes[i]).min(frames))
  }
}

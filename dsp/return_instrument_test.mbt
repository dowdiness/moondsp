// One unwrapped clock reads both parts of a score. Delay and room are
// wet-only processors. Only the tap changes between routing experiments.

///|
const RETURN_CELL = 48000000.0

///|
/// Optional, caller-owned storage. A reset starts a new musical time line
/// without rewinding the recorder. Store contributions before monitor gain.
priv struct ReturnLog {
  dry : @dsp.StereoBuffer
  echo : @dsp.StereoBuffer
  room : @dsp.StereoBuffer
  cell : FixedArray[Int32]
  phase : FixedArray[Double]
  rate : FixedArray[Int32]
  at : FixedArray[Int32]
  rms : FixedArray[Double]
  hz : FixedArray[Double]
  pulse : FixedArray[Bool]
  gap : FixedArray[Int32]
  drive : FixedArray[Double]
  next : FixedArray[Int32]
  mut ticks : Int32
}

///|
fn ReturnLog::ReturnLog(n : Int32) -> ReturnLog {
  let ticks = n / 48
  {
    dry: @dsp.StereoBuffer::filled(n, init=@float.not_a_number),
    echo: @dsp.StereoBuffer::filled(n, init=@float.not_a_number),
    room: @dsp.StereoBuffer::filled(n, init=@float.not_a_number),
    cell: FixedArray::make(n, -2),
    phase: FixedArray::make(n, -1),
    rate: FixedArray::make(n, -1),
    at: FixedArray::make(ticks, -1),
    rms: FixedArray::make(ticks, -1),
    hz: FixedArray::make(ticks, -1),
    pulse: FixedArray::make(ticks, false),
    gap: FixedArray::make(ticks, -1),
    drive: FixedArray::make(ticks, 2),
    next: FixedArray::make(ticks, -1),
    ticks: 0,
  }
}

///|
priv struct ReturnBand {
  score : ReplyScore
  skin : DrumHead
  tap : DrumHead
  bars : FixedArray[Chime]
  mut drum : Float
  mut metal : Float
}

///|
fn ReturnBand::ReturnBand(score : ReplyScore) -> ReturnBand {
  {
    score,
    skin: DrumHead(false),
    tap: DrumHead(true),
    bars: score.keys.map(k => Chime(k, true)),
    drum: 0,
    metal: 0,
  }
}

///|
fn ReturnBand::reset(s : ReturnBand) -> Unit {
  s.skin.start(0, 0, false)
  s.tap.start(0, 0, false)
  for bar in s.bars {
    bar.strike(0)
  }
  s.drum = 0
  s.metal = 0
}

///|
fn ReturnBand::play(s : ReturnBand, cell : Int32) -> Unit {
  if cell >= 0 {
    let seq = s.score
    let i = cell % seq.a.length()
    if seq.a[i] > 0 {
      let head = if i % 4 == 0 { s.skin } else { s.tap }
      head.start(seq.bass[i % seq.bass.length()], seq.a[i], false)
    }
    if seq.b[i] > 0 {
      s.bars[seq.bars[i]].strike(seq.b[i])
    }
  }
  s.drum = s.skin.tick() + s.tap.tick()
  s.metal = 0
  for bar in s.bars {
    s.metal += bar.tick()
  }
}

///|
/// Cache a view for every possible prefix during construction. Slicing in
/// excite() builds stereo and channel view objects on Wasm-GC and JS.
priv struct ReturnSpan {
  input : @dsp.StereoView
  echo : @dsp.MutStereoView
  room : @dsp.MutStereoView
}

///|
priv struct Return64 {
  clock : ReturnClock
  band : ReturnBand
  delay : @dsp.StereoDelay
  reverb : @dsp.StereoReverb
  dry : @dsp.StereoBuffer
  send : @dsp.StereoBuffer
  echo : @dsp.StereoBuffer
  room : @dsp.StereoBuffer
  spans : FixedArray[ReturnSpan]
  mut frame : Int32
  mut phase : Double
  mut step : Int32
}

///|
fn Return64::Return64(
  score : ReplyScore,
  plan : ReturnPlan,
) -> Return64 raise @dsp.DspValueError {
  guard plan.send.is_finite() &&
    plan.changed.is_finite() &&
    plan.change_at >= -1 &&
    (
      plan.restore_at == -1 ||
      (plan.change_at >= 0 && plan.restore_at > plan.change_at)
    ) else {
    abort("invalid effect send")
  }
  let fs = @dsp.SampleRate(48000)
  let config = @dsp.StereoDelayConfig(
    left_beats=0.375,
    right_beats=0.625,
    feedback=0.49,
    damping=0.31,
  )
  let send = @dsp.StereoBuffer::filled(48)
  let echo = @dsp.StereoBuffer::filled(48)
  let room = @dsp.StereoBuffer::filled(48)
  {
    clock: ReturnClock(plan),
    band: ReturnBand(score),
    delay: @dsp.StereoDelay(fs, config~, max_delay_seconds=0.35),
    reverb: @dsp.StereoReverb(fs, decay_seconds=1.85, damping=0.39),
    dry: @dsp.StereoBuffer::filled(48),
    send,
    echo,
    room,
    spans: FixedArray::makei(48, i => {
      input: send[:i + 1],
      echo: echo.mut_view(end=i + 1),
      room: room.mut_view(end=i + 1),
    }),
    frame: 0,
    phase: 0,
    step: 0,
  }
}

///|
fn Return64::reset(s : Return64) -> Unit {
  s.clock.reset()
  s.band.reset()
  s.delay.reset()
  s.reverb.reset()
  s.frame = 0
  s.phase = 0
  s.step = 0
}

///|
/// Synthesize only up to the next read. Every sample in this span uses
/// the same rate. Delay input may change at any frame inside the span.
fn Return64::excite(
  s : Return64,
  start : Int32,
  count : Int32,
  log : ReturnLog?,
) -> Unit {
  let p = s.clock.plan
  for i in 0..<count {
    let cell = if s.phase >= s.step.to_double() * RETURN_CELL {
      s.step += 1
      s.step - 1
    } else {
      -1
    }
    s.band.play(cell)
    let l = 0.62F * s.band.drum + 0.36F * s.band.metal
    let r = 0.56F * s.band.drum + 0.58F * s.band.metal
    s.dry.left()[i] = l
    s.dry.right()[i] = r
    let send = if p.change_at >= 0 &&
      s.frame >= p.change_at &&
      (p.restore_at < 0 || s.frame < p.restore_at) {
      p.changed
    } else {
      p.send
    }
    s.send.left()[i] = send * l
    s.send.right()[i] = send * r
    s.phase += s.clock.rate.to_double()
    s.frame += 1
    if log is Some(t) {
      t.cell[start + i] = cell
      t.rate[start + i] = s.clock.rate
      t.phase[start + i] = s.phase
    }
  }
  let span = s.spans[count - 1]
  s.delay.process(input=span.input, output=span.echo)
  for i in 0..<count {
    s.send.left()[i] = 0.45F * s.dry.left()[i] + s.echo.left()[i]
    s.send.right()[i] = 0.45F * s.dry.right()[i] + s.echo.right()[i]
  }
  s.reverb.process(input=span.input, output=span.room)
}

///|
fn Return64::listen(
  s : Return64,
  out : @dsp.StereoBuffer,
  start : Int32,
  count : Int32,
  monitor : Float,
  log : ReturnLog?,
) -> Unit {
  let c = s.clock
  let m = c.meter
  for i in 0..<count {
    let n = start + i
    let dl = s.dry.left()[i]
    let dr = s.dry.right()[i]
    let el = s.echo.left()[i]
    let er = s.echo.right()[i]
    let rl = 2.65F * s.room.left()[i]
    let rr = 2.65F * s.room.right()[i]
    let wl = el + rl
    let wr = er + rr
    let l = dl + wl
    let r = dr + wr
    let read = match c.plan.tap {
      Disconnected => m.observe(0, 0)
      Dry => m.observe(dl, dr)
      Echo => m.observe(el, er)
      Room => m.observe(rl, rr)
      Wet => m.observe(wl, wr)
      Mix => m.observe(l, r)
    }
    if read {
      let rms = m.rms()
      let hz = m.brightness_hz()
      let pulse = c.commit(rms, hz)
      if log is Some(t) {
        let k = t.ticks
        t.at[k] = n
        t.rms[k] = rms
        t.hz[k] = hz
        t.pulse[k] = pulse
        t.gap[k] = c.detector.interval_ms
        t.drive[k] = c.drive
        t.next[k] = c.rate
        t.ticks += 1
      }
    }
    out.left()[n] = monitor * l
    out.right()[n] = monitor * r
    if log is Some(t) {
      t.dry.left()[n] = dl
      t.dry.right()[n] = dr
      t.echo.left()[n] = el
      t.echo.right()[n] = er
      t.room.left()[n] = rl
      t.room.right()[n] = rr
    }
  }
}

///|
fn Return64::block(
  s : Return64,
  out : @dsp.StereoBuffer,
  start : Int32,
  end : Int32,
  log : ReturnLog?,
  monitor~ : Float = 1.0,
  reset_at~ : Int32 = -1,
) -> Unit {
  let mut n = start
  while n < end {
    if n == reset_at {
      s.reset()
    }
    let stop = if reset_at > n { end.min(reset_at) } else { end }
    let count = (stop - n).min(48 - s.frame % 48)
    s.excite(n, count, log)
    s.listen(out, n, count, monitor, log)
    n += count
  }
}

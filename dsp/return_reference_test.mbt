// Offline verifier. Recover the clock from the audio with separate channel
// filters, absolute read indices and complete feature history. Then render
// those onsets again and run each effect in ONE pass over the whole take.

///|
fn reference_return_rate(
  plan : ReturnPlan,
  ms : Int32,
  phase : Double,
  bend : Double,
) -> Int32 {
  let steady = plan.base
  let raw = steady + bend.round().to_int()
  let position = phase / 48.0
  let drift = (position - ms.to_double() * steady.to_double()).to_int()
  let next = match plan.motion {
    Free | Legacy => raw
    Corrected => raw - drift / 215
    Paired => {
      let elapsed = ms % 250
      let room = (24000 - steady).min(steady - 2000).min(steady / 2)
      if elapsed < 125 {
        raw.max(steady - room).min(steady + room)
      } else {
        steady - drift / (250 - elapsed)
      }
    }
    Anchored => {
      let end = (ms / 500 + 1) * 500
      let left = end - ms
      let distance = (end.to_double() * steady.to_double() - position).to_int()
      let wish = if left > 200 {
        raw
      } else {
        steady - drift / left + (raw - steady) * (left - 1) / 200
      }
      let rest = (distance - wish).clamp(
        min=(left - 1) * 2000,
        max=(left - 1) * 24000,
      )
      distance - rest
    }
  }
  next.max(2000).min(24000)
}

///|
fn tap_sample(
  tap : ReturnTap,
  dry : Float,
  echo : Float,
  room : Float,
) -> Float {
  match tap {
    Disconnected => 0
    Dry => dry
    Echo => echo
    Room => room
    Wet => echo + room
    Mix => dry + (echo + room)
  }
}

///|
fn verify_return_clock(plan : ReturnPlan, t : ReturnLog) -> Unit raise {
  let a = ChannelReference(48000)
  let b = ChannelReference(48000)
  let levels = FixedArray::make(t.ticks, 0.0)
  let signal = FixedArray::make(t.ticks, 0.0)
  let hits = AttackHistory()
  let mut rate = plan.base
  let mut phase = 0.0
  let mut cell = -1
  let mut level = 0.0
  let mut colour = 0.0
  let mut dc = 0.0
  let mut bend = 0.0
  let mut l = 0.0F
  let mut r = 0.0F
  assert_eq(t.ticks, t.cell.length() / 48)
  for n, event in t.cell {
    let i = (phase / 48000000.0).floor().to_int()
    let due = if i > cell { i } else { -1 }
    cell = i
    phase += rate.to_double()
    guard event == due && t.rate[n] == rate && t.phase[n] == phase else {
      fail(
        "frame \{n} expected cell/rate/phase \{due} \{rate} \{phase}, got \{event} \{t.rate[n]} \{t.phase[n]}",
      )
    }
    let x = tap_sample(
      plan.tap,
      t.dry.left()[n],
      t.echo.left()[n],
      t.room.left()[n],
    )
    let y = tap_sample(
      plan.tap,
      t.dry.right()[n],
      t.echo.right()[n],
      t.room.right()[n],
    )
    a.add(x, l)
    b.add(y, r)
    l = x
    r = y
    if n % 48 != 47 {
      continue
    }
    let k = n / 48
    let p = (a.p + b.p) * 0.5
    levels[k] = p.sqrt()
    let hz = reference_brightness(48000, p, (a.d + b.d) * 0.5)
    let sensitivity = knob_sensitivity(plan, k)
    let scaled = AttackRule(
      past=plan.rule.past,
      low=plan.rule.low / sensitivity,
      high=plan.rule.high / sensitivity,
      gap_ms=plan.rule.gap_ms,
    )
    let pulse = hits.crossing(levels, k, scaled)
    guard t.at[k] == n &&
      (levels[k] - t.rms[k]).abs() < 1.0e-13 &&
      (hz - t.hz[k]).abs() < 1.0e-8 &&
      t.pulse[k] == pulse &&
      t.gap[k] == hits.interval else {
      fail(
        "frame \{n} expected RMS/Hz/pulse/gap \{levels[k]} \{hz} \{pulse} \{hits.interval}, got \{t.rms[k]} \{t.hz[k]} \{t.pulse[k]} \{t.gap[k]} at \{t.at[k]}",
      )
    }
    let amp = levels[k] / (levels[k] + 0.13)
    let bright = p / (p + 0.00035) * (hz - 270.0) / (hz + 270.0)
    let s = amp - level
    let h = bright - colour
    let kick = if k - hits.previous < 42 { 1.0 } else { 0.0 }
    signal[k] = match plan.feature {
      Loudness => s
      Brightness => h
      Both => s + h
      Attack => kick
      Spacing =>
        if hits.interval == 0 {
          0.0
        } else {
          1.0 - hits.interval.to_double() / 250.0
        }
      Blend => 0.5 * s + 0.5 * h + 0.6 * kick
      Tail => p / (0.00035 + p)
    }
    level = (419.0 * level + amp) / 420.0
    colour = (419.0 * colour + bright) / 420.0
    let ms = k + 1
    let silent = plan.cut_ms != -1 && ms >= plan.cut_ms && ms < plan.cut_ms + 20
    let drive = if silent || k < plan.lag {
      0.0
    } else {
      @math.tanh(signal[k - plan.lag] * plan.gain)
    }
    let ratio = match plan.motion {
      Legacy => {
        let y = 0.47 * (drive - dc)
        dc = (214.0 * dc + drive) / 215.0
        y
      }
      _ => @math.exp(1.38 * drive) - 1.0
    }
    bend = (9.0 * bend + ratio * plan.base.to_double()) / 10.0
    rate = reference_return_rate(plan, ms, phase, bend)
    guard (t.drive[k] - drive).abs() < 1.0e-10 && t.next[k] == rate else {
      fail(
        "read \{n} for frame \{n+1} expected drive/rate \{drive} \{rate}, got \{t.drive[k]} \{t.next[k]}",
      )
    }
  }
}

///|
fn exact_return(x : Float, y : Float) -> Bool {
  x.is_finite() && x.reinterpret_as_uint() == y.reinterpret_as_uint()
}

///|
/// The voices and effects are the existing primitives. Score lookup, dry
/// mix, stereo sends and routing are independent of the span renderer.
fn verify_return_audio(
  score : ReplyScore,
  plan : ReturnPlan,
  t : ReturnLog,
  output : @dsp.StereoBuffer,
) -> Unit raise {
  let n = output.length()
  let skin = DrumHead(false)
  let tap = DrumHead(true)
  let bars = score.keys.map(k => Chime(k, true))
  let input = @dsp.StereoBuffer::filled(n)
  let wet = @dsp.StereoBuffer::filled(n)
  for i, cell in t.cell {
    if cell >= 0 {
      let j = cell % score.a.length()
      if score.a[j] != 0 {
        let head = if cell % 4 == 0 { skin } else { tap }
        head.start(score.bass[cell % score.bass.length()], score.a[j], false)
      }
      if score.b[j] != 0 {
        bars[score.bars[j]].strike(score.b[j])
      }
    }
    let drum = skin.tick() + tap.tick()
    let mut bells = 0.0F
    for bar in bars {
      bells += bar.tick()
    }
    let a = drum * 0.62F + bells * 0.36F
    let b = drum * 0.56F + bells * 0.58F
    guard exact_return(a, t.dry.left()[i]) && exact_return(b, t.dry.right()[i]) else {
      fail(
        "dry frame \{i} wanted \{a},\{b} got \{t.dry.left()[i]},\{t.dry.right()[i]}",
      )
    }
    let send = if plan.change_at == -1 ||
      i < plan.change_at ||
      (plan.restore_at != -1 && i >= plan.restore_at) {
      plan.send
    } else {
      plan.changed
    }
    input.left()[i] = a * send
    input.right()[i] = b * send
  }
  let fs = @dsp.SampleRate(48000)
  let config = @dsp.StereoDelayConfig(
    left_beats=0.375,
    right_beats=0.625,
    feedback=0.49,
    damping=0.31,
  )
  let delay = @dsp.StereoDelay(fs, config~)
  delay.process(input=input[:], output=wet.mut_view())
  for
    (x, y, dry, echo) in [
      (input.left(), wet.left(), t.dry.left(), t.echo.left()),
      (input.right(), wet.right(), t.dry.right(), t.echo.right()),
    ] {
    for i in 0..<n {
      guard exact_return(y[i], echo[i]) else {
        fail("echo frame \{i} expected \{y[i]}, got \{echo[i]}")
      }
      x[i] = 0.45F * dry[i] + y[i]
    }
  }
  let room = @dsp.StereoReverb(fs, decay_seconds=1.85, damping=0.39)
  room.process(input=input[:], output=wet.mut_view())
  for
    (y, dry, echo, tail, mix) in [
      (wet.left(), t.dry.left(), t.echo.left(), t.room.left(), output.left()),
      (
        wet.right(),
        t.dry.right(),
        t.echo.right(),
        t.room.right(),
        output.right(),
      ),
    ] {
    for i in 0..<n {
      let verb = 2.65F * y[i]
      let sum = dry[i] + (echo[i] + verb)
      guard exact_return(verb, tail[i]) && exact_return(sum, mix[i]) else {
        fail(
          "room/mix frame \{i} expected \{verb},\{sum} got \{tail[i]},\{mix[i]}",
        )
      }
    }
  }
}

// Absolute frame reference. Reuse the two synthesis primitives and #684's
// score reader. No call to Reply, DuetPart, ControlMeter or AttackDetector.

///|
/// Express the target as an absolute position at the *next* millisecond.
/// Compute the advance from the score reader's unwrapped clock. No offset
/// accumulator, block cursor, countdown or in-place rate update here.
fn reply_reference_rate(
  clock : ScoreReader,
  other : DuetTrack,
  history : AttackHistory,
  n : Int32,
  route : ReplyRoute,
  to_b~ : Bool,
  anchor~ : Bool,
  lead~ : Int32,
) -> Double {
  guard n > 0 else { return 8.0 }
  let k = n / 48 - 1
  let strength = if to_b { 1400.0 } else { 2500.0 }
  let level = (other.rms[k] * strength).floor().min(480.0)
  let age = k - history.previous
  let impulse = if age < (if to_b { 190 } else { 100 }) { 384.0 } else { 0.0 }
  let distance = if anchor && n % 24000 >= 19200 {
    0.0
  } else {
    match route {
      NoReply => 0.0
      FollowRms => -level
      Pulse => -impulse
      Hybrid => -((level + impulse) / 2.0).floor()
      Interval => {
        let ms = history.interval
        if ms > 0 {
          (500.0 - 2.0 * ms.to_double()).max(-400.0).min(400.0)
        } else {
          0.0
        }
      }
      Colour =>
        if !to_b {
          -level
        } else if other.rms[k] >= 0.01 {
          -(other.hz[k] * 0.8).floor().min(480.0)
        } else {
          0.0
        }
    }
  }
  let goal = (n + 48 - lead).to_double() * 8.0 + 48.0 * distance
  let now = (clock.step - 1).to_double() * 48000.0 + clock.phase
  ((goal - now) / 48.0).max(2.0).min(14.0)
}

///|
fn reply_reference(
  score : ReplyScore,
  route : ReplyRoute,
  frames : Int32,
  edit~ : Bool,
  anchor~ : Bool = false,
  back~ : Bool = true,
  accents~ : Bool = false,
  ring~ : Bool = false,
  lead~ : Int32 = 0,
) -> ReplyTrace {
  let log = ReplyTrace(frames)
  let a = ScoreReader(score.a, log.a.audio, 8)
  let b = ScoreReader(score.b, log.b.audio, 8)
  // A silent lead-in moves both scores relative to the fixed read grid.
  a.phase = (48000 - 8 * lead).to_double()
  b.phase = a.phase
  let left = AttackHistory()
  let right = AttackHistory()
  let rule_a = AttackRule(
    past=1.5,
    low=0.003,
    high=if accents { 0.19 } else { 0.055 },
    gap_ms=50,
  )
  let rule_b = AttackRule(
    past=1.5,
    low=0.003,
    high=if accents { 0.105 } else { 0.006 },
    gap_ms=50,
  )
  let bass = DrumHead(false)
  let pickup = DrumHead(true)
  let bars = score.keys.map(pitch => Chime(pitch, !ring))
  for n in 0..<frames {
    if n % 48 == 0 {
      if back {
        a.rate = reply_reference_rate(
          a,
          b.track,
          right,
          n,
          route,
          to_b=false,
          anchor~,
          lead~,
        )
      }
      b.rate = reply_reference_rate(
        b,
        a.track,
        left,
        n,
        route,
        to_b=true,
        anchor~,
        lead~,
      )
    }
    let v = a.read(n)
    if v > 0 {
      let i = a.step - 1
      let level = if i != 16 { v } else if edit { 1.0F } else { 0.10F }
      a.track.velocity[n] = level
      let head = if i % 4 == 0 { bass } else { pickup }
      head.start(score.bass[i % score.bass.length()], level, false)
    }
    let w = b.read(n)
    if w > 0 {
      bars[score.bars[(b.step - 1) % score.bars.length()]].strike(w)
    }
    a.write(n, bass.tick() + pickup.tick())
    let mut y = 0.0F
    for bar in bars {
      y += bar.tick()
    }
    b.write(n, y)
    if n % 48 == 47 {
      let k = n / 48
      log.a.pulse[k] = left.crossing(a.track.rms, k, rule_a)
      log.b.pulse[k] = right.crossing(b.track.rms, k, rule_b)
      log.a.interval[k] = left.interval
      log.b.interval[k] = right.interval
    }
  }
  log
}

// Independent 48 kHz score reader for #670. Only the preallocated trace
// layout, links, scalar Q32 sine and step quantization are shared. No Duet,
// ControlMeter, Burst, instrument, event cursor or block scheduler here.

///|
priv struct ScoreReader {
  score : FixedArray[Float]
  track : DuetTrack
  mut step : Int32
  mut phase : Double
  mut rate : Double
  mut p : Double
  mut d : Double
}

///|
fn ScoreReader::ScoreReader(
  score : FixedArray[Float],
  track : DuetTrack,
  rate : Double,
) -> ScoreReader {
  { score, track, step: 0, phase: 48000, rate, p: 0, d: 0, }
}

///|
fn ScoreReader::read(self : ScoreReader, n : Int32) -> Float {
  let crossing = self.phase >= 48000.0
  let v = if crossing {
    self.score[self.step % self.score.length()]
  } else {
    0.0F
  }
  self.track.cell[n] = if crossing { self.step } else { -1 }
  self.track.velocity[n] = v
  if crossing {
    self.step += 1
    self.phase -= 48000.0
  }
  v
}

///|
fn ScoreReader::write(self : ScoreReader, n : Int32, sample : Float) -> Unit {
  let t = self.track
  t.dry[n] = sample
  t.rate[n] = self.rate
  self.phase += self.rate
  t.phase[n] = self.phase
  let y = sample.to_double()
  let dx = y - (if n == 0 { 0.0 } else { t.dry[n - 1].to_double() })
  self.p += (y * y - self.p) / 384.0
  self.d += (dx * dx - self.d) / 384.0
  if n % 48 == 47 {
    let i = n / 48
    t.ticks = i + 1
    t.at[i] = n
    t.rms[i] = self.p.sqrt()
    t.hz[i] = if self.p <= 1.0e-12 {
      0.0
    } else {
      let r = (self.d / (4.0 * self.p + 1.0e-18)).min(1.0).max(0.0)
      48000.0 / @math.PI * @math.asin(r.sqrt())
    }
  }
}

///|
/// Use age since strike for the modal phases and explicit Q32 accumulators
/// for the moving-pitch PM pair. The edit can exceed one turn.
fn duet_reference(k : DuetLinks, edit : Bool, frames : Int32) -> DuetLog {
  let log = DuetLog(frames)
  let a = ScoreReader(
    [1, 0, 0.45, 0, 0.75, 0.40, 0, 0.55, 1, 0, 0, 0.32, 0.72, 0, 0.50, 0.38],
    log.a,
    k.base_a,
  )
  let b = ScoreReader(
    [0.65, 0, 0.40, 0.95, 0, 0.36, 0, 0.55, 0.86, 0, 0.42, 0.30],
    log.b,
    k.base_b,
  )
  let decay = (tau : Double) => Float::from_double(@math.exp(-1.0 / tau))
  let vol = decay(960)
  let index = decay(384)
  let drop = decay(576)
  let low = decay(660)
  let mid = decay(350)
  let high = decay(177)
  let u = drum_units(1237.0F / 48000.0F)
  let v = drum_units(2179.0F / 48000.0F)
  let w = drum_units(3293.0F / 48000.0F)
  let blend = 1.0 - @math.exp(-1.0 / 12.0)
  let mut modulator = 0U
  let mut carrier = 0U
  let mut amp = 0.0F
  let mut depth = 0.0F
  let mut pitch = 0.0F
  let mut x = 0.0F
  let mut y = 0.0F
  let mut z = 0.0F
  let mut strike_a = -7680
  let mut strike_b = -5280
  for n in 0..<frames {
    // The preceding window is first usable *here*, even across a block edge.
    if n > 0 && n % 48 == 0 {
      let j = n / 48 - 1
      let to_a = k.base_a + k.back * log.b.rms[j]
      let bright = (log.a.hz[j] - k.knee_hz).max(0.0) / 1000.0
      let to_b = k.base_b + k.per_khz * bright + k.per_rms * log.a.rms[j]
      a.rate += blend * (to_a.min(24.0).max(2.0) - a.rate)
      b.rate += blend * (to_b.min(24.0).max(2.0) - b.rate)
    }
    let va = a.read(n)
    let vb = b.read(n)
    if va > 0 {
      strike_a = n
      carrier = 0U
      modulator = 0U
      amp = 0.75F * va
      pitch = 192.0F / 48000.0F * va
      depth = if edit && a.step == 17 {
        log.edits += 1
        log.edit_at = n
        1.35F * va
      } else {
        0.44F * va
      }
    }
    if vb > 0 {
      strike_b = n
      x = 0.30F * vb
      y = 0.17F * vb
      z = 0.10F * vb
    }
    let age = n - strike_a
    let bass = if age < 7680 {
      let step = 144.0F / 48000.0F + (if age < 4608 { pitch } else { 0.0F })
      let offset = if age < 3072 {
        depth * @trig.sine_of_q32(modulator)
      } else {
        0.0F
      }
      let units = (offset.to_double() * 4294967296.0)
        .to_int64()
        .to_int()
        .reinterpret_as_uint()
      let sample = amp * @trig.sine_of_q32(carrier + units)
      carrier += drum_units(step)
      modulator += drum_units(3.125F * step)
      amp *= vol
      if age < 3072 {
        depth *= index
      }
      if age < 4608 {
        pitch *= drop
      }
      sample
    } else {
      0.0F
    }
    let m = n - strike_b
    let j = m.reinterpret_as_uint()
    let lo = if m < 5280 { x * @trig.sine_of_q32(j * u) } else { 0.0F }
    let mi = if m < 2800 { y * @trig.sine_of_q32(j * v) } else { 0.0F }
    let hi = if m < 1416 { z * @trig.sine_of_q32(j * w) } else { 0.0F }
    if m < 5280 {
      x *= low
    }
    if m < 2800 {
      y *= mid
    }
    if m < 1416 {
      z *= high
    }
    a.write(n, bass)
    b.write(n, lo + mi + hi)
  }
  log
}

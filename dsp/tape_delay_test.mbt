///|
test "TapeDelay defaults and finite knob clamping at construction" {
  let echo = @dsp.TapeDelay(48000.0)
  assert_eq(echo.max_time(), 1.0)
  assert_true((echo.time() - 0.35).abs() < 1.0e-5)
  assert_true((echo.current_time() - 0.35).abs() < 1.0e-5)
  assert_eq(echo.feedback(), 0.45)
  assert_eq(echo.mix(), 0.35)

  // Short max_time clamps default time (0.35) safely instead of raising.
  let short = @dsp.TapeDelay(48000.0, max_time=0.2)
  assert_true((short.max_time() - 0.2).abs() < 1.0e-5)
  assert_true((short.time() - 0.2).abs() < 1.0e-5)

  // Out-of-range finite knobs clamp to physical limits.
  let clamped = @dsp.TapeDelay(
    48000.0,
    max_time=0.5,
    time=9.0,
    feedback=5.0,
    tone=1.0,
    low_cut=0.0,
    glide=-1.0,
    mix=2.0,
  )
  assert_true((clamped.time() - 0.5).abs() < 1.0e-5)
  assert_eq(clamped.feedback(), 1.2)
  assert_eq(clamped.mix(), 1.0)
}

///|
test "TapeDelay rejects invalid geometry and non-finite constructor parameters" {
  let nan : Float = 0.0 / 0.0
  let inf : Float = @float.infinity
  assert_true((Some(@dsp.TapeDelay(0.0)) catch { _ => None }) is None)
  assert_true((Some(@dsp.TapeDelay(-48000.0)) catch { _ => None }) is None)
  assert_true((Some(@dsp.TapeDelay(nan)) catch { _ => None }) is None)
  assert_true((Some(@dsp.TapeDelay(inf)) catch { _ => None }) is None)

  assert_true(
    (Some(@dsp.TapeDelay(48000.0, max_time=0.0)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, max_time=-0.1)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, max_time=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, max_time=inf)) catch { _ => None }) is None,
  )
  // Less than 1 sample at 1000 Hz
  assert_true(
    (Some(@dsp.TapeDelay(1000.0, max_time=0.0005)) catch { _ => None }) is None,
  )
  // Exceeds maximum buffer sample limit
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, max_time=1000.0)) catch { _ => None }) is None,
  )

  // Non-finite knob parameters fail fast at construction (no silent fallback).
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, time=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, feedback=inf)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, tone=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, low_cut=inf)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, glide=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.TapeDelay(48000.0, mix=nan)) catch { _ => None }) is None,
  )
}

///|
test "TapeDelay exact integer and fractional impulse timing with clean headroom" {
  // Integer delay: 10 samples at 1000 Hz, 100% wet, 0 feedback.
  let echo = @dsp.TapeDelay(
    1000.0,
    max_time=0.1,
    time=0.01,
    feedback=0.0,
    mix=1.0,
  )
  assert_eq(echo.tick(1.0), 0.0)
  for _ in 1..<10 {
    assert_eq(echo.tick(0.0), 0.0)
  }
  // Unit impulse passes through soft_ceiling with exact 0.00 dB transparency.
  assert_true((echo.tick(0.0) - 1.0).abs() < 1.0e-6)
  assert_eq(echo.tick(0.0), 0.0)

  // Fractional delay: 10.5 samples at 1000 Hz -> 50/50 split across samples 10 and 11.
  let frac = @dsp.TapeDelay(
    1000.0,
    max_time=0.1,
    time=0.0105,
    feedback=0.0,
    mix=1.0,
  )
  assert_eq(frac.tick(1.0), 0.0)
  for _ in 1..<10 {
    assert_eq(frac.tick(0.0), 0.0)
  }
  assert_true((frac.tick(0.0) - 0.5).abs() < 1.0e-5)
  assert_true((frac.tick(0.0) - 0.5).abs() < 1.0e-5)
  assert_eq(frac.tick(0.0), 0.0)
}

///|
test "TapeDelay linear dry/wet mix blends in place cleanly" {
  let echo = @dsp.TapeDelay(
    1000.0,
    max_time=0.1,
    time=0.01,
    feedback=0.0,
    mix=0.35,
  )
  let buf = FixedArray::make(20, (0.0 : Float))
  buf[0] = 1.0
  echo.process(buf.mut_view())
  // Dry component at sample 0 is (1 - 0.35) = 0.65; wet echo at sample 10 is 0.35.
  assert_true((buf[0] - 0.65).abs() < 1.0e-5)
  assert_true((buf[10] - 0.35).abs() < 1.0e-5)

  // Mix = 0.0 passes exact dry signal; set_mix(1.0) switches to exact wet.
  let dry = @dsp.TapeDelay(
    1000.0,
    max_time=0.1,
    time=0.01,
    feedback=0.0,
    mix=0.0,
  )
  assert_eq(dry.tick(0.75), 0.75)
  dry.set_mix(1.0)
  assert_eq(dry.mix(), 1.0)
  assert_eq(dry.tick(1.0), 0.0)
}

///|
test "TapeDelay damps high frequencies across repeats" {
  let sr : Float = 48000.0
  // 20 ms delay = 960 samples; dark tone = 1000 Hz vs bright tone = 16000 Hz.
  let dark = @dsp.TapeDelay(
    sr,
    max_time=0.1,
    time=0.02,
    feedback=0.8,
    tone=1000.0,
    mix=1.0,
  )
  let bright = @dsp.TapeDelay(
    sr,
    max_time=0.1,
    time=0.02,
    feedback=0.8,
    tone=16000.0,
    mix=1.0,
  )
  // Feed a short 48-sample Nyquist burst (+0.5, -0.5, ...).
  for i in 0..<48 {
    let x : Float = if i % 2 == 0 { 0.5 } else { -0.5 }
    ignore(dark.tick(x))
    ignore(bright.tick(x))
  }
  // Skip to the 3rd repeat window (~2880..2928 samples) and measure RMS energy.
  for _ in 48..<2880 {
    ignore(dark.tick(0.0))
    ignore(bright.tick(0.0))
  }
  let mut dark_energy : Float = 0.0
  let mut bright_energy : Float = 0.0
  for _ in 0..<96 {
    let d = dark.tick(0.0)
    let b = bright.tick(0.0)
    dark_energy = dark_energy + d * d
    bright_energy = bright_energy + b * b
  }
  // Darker tone must attenuate high-frequency repeat energy dramatically more.
  assert_true(bright_energy > 0.01)
  assert_true(dark_energy < bright_energy * 0.05)
}

///|
test "TapeDelay remains bounded and DC-stable under self-oscillation" {
  let echo = @dsp.TapeDelay(
    48000.0,
    max_time=0.1,
    time=0.02,
    feedback=1.15,
    tone=2500.0,
    low_cut=30.0,
    mix=1.0,
  )
  // Drive with an impulse + sustained +0.1 DC bias for 0.5 s (24,000 samples).
  let mut max_abs : Float = 0.0
  let mut dc_sum : Double = 0.0
  for i in 0..<24000 {
    let x : Float = if i == 0 { 1.0 } else if i < 2000 { 0.1 } else { 0.0 }
    let y = echo.tick(x)
    assert_true(y.is_finite())
    if y.abs() > max_abs {
      max_abs = y.abs()
    }
    if i >= 12000 {
      dc_sum = dc_sum + y.to_double()
    }
  }
  // Strictly bounded (soft_ceiling caps tape bus <= 2.0, feedback sat <= 1.0).
  assert_true(max_abs <= 2.0)
  // DC mean over the second half stays near zero (no DC latch).
  let dc_mean = (dc_sum / 12000.0).abs()
  assert_true(dc_mean < 0.02)
}

///|
test "TapeDelay smooth capstan glide has zero overshoot and zero Float32 stall" {
  let sr : Float = 48000.0
  let echo = @dsp.TapeDelay(
    sr,
    max_time=1.0,
    time=0.1,
    feedback=0.5,
    glide=0.05,
    mix=1.0,
  )
  // Step target from 0.1 s (4800 samples) to 0.4 s (19200 samples).
  echo.set_time(0.4)
  let mut prev_samples = echo.current_time() * sr
  let mut max_step : Float = 0.0
  for _ in 0..<48000 {
    ignore(echo.tick(0.0))
    let cur_samples = echo.current_time() * sr
    let delta = cur_samples - prev_samples
    // Never overshoots target (0.4 s = 19200 samples).
    assert_true(cur_samples <= 19200.0 + 1.0e-3)
    // Monotonically non-decreasing on an upward step.
    assert_true(delta >= -1.0e-4)
    if delta > max_step {
      max_step = delta
    }
    prev_samples = cur_samples
  }
  // Capstan slowdown slew stays within +0.5 samples/sample.
  assert_true(max_step <= 0.505)
  // Converges to exact target (no Float32 ULP stall at 19197.65).
  assert_eq(echo.current_time(), echo.time())

  // snap_time jumps immediately with zero glide.
  echo.snap_time(0.15)
  assert_true((echo.current_time() - 0.15).abs() < 1.0e-5)

  // Sub-sample positive glide (turns >= 0.5) enters instant-snap mode consistently.
  echo.set_glide(1.0e-7)
  echo.set_time(0.3)
  assert_true((echo.current_time() - 0.3).abs() < 1.0e-5)
}

///|
test "TapeDelay downward glide respects speedup slew and mid-glide retargeting stays continuous" {
  let sr : Float = 48000.0
  let echo = @dsp.TapeDelay(
    sr,
    max_time=1.0,
    time=0.4,
    feedback=0.5,
    glide=0.05,
    mix=1.0,
  )
  // Step downward from 0.4 s (19200 samples) to 0.1 s (4800 samples).
  echo.set_time(0.1)
  let mut prev_samples = echo.current_time() * sr
  let mut min_step : Float = 0.0
  for i in 0..<40000 {
    ignore(echo.tick(0.0))
    let cur_samples = echo.current_time() * sr
    let delta = cur_samples - prev_samples
    // Never undershoots target (4800 samples).
    assert_true(cur_samples >= 4800.0 - 1.0e-2)
    if delta < min_step {
      min_step = delta
    }
    prev_samples = cur_samples
    // Mid-glide retargeting at sample 1000 must preserve continuity.
    if i == 1000 {
      let before = echo.current_time()
      echo.set_time(0.25)
      let after = echo.current_time()
      assert_true((after - before).abs() < 1.0e-5)
      echo.set_time(0.1)
    }
  }
  // Capstan speedup slew stays within -1.0 samples/sample (+1 octave).
  assert_true(min_step >= -1.005)
  assert_eq(echo.current_time(), echo.time())
}

///|
test "TapeDelay per-sample drift and block-partition invariance" {
  let sr : Float = 1000.0
  let a = @dsp.TapeDelay(
    sr,
    max_time=0.1,
    time=0.02,
    feedback=0.6,
    tone=300.0,
    glide=0.02,
    mix=0.4,
  )
  let b = @dsp.TapeDelay(
    sr,
    max_time=0.1,
    time=0.02,
    feedback=0.6,
    tone=300.0,
    glide=0.02,
    mix=0.4,
  )
  let n = 128
  let in_a = FixedArray::make(n, (0.0 : Float))
  let in_b = FixedArray::make(n, (0.0 : Float))
  let drift = FixedArray::make(n, (0.0 : Float))
  for i in 0..<n {
    let x : Float = if i % 17 == 0 { 0.8 } else { -0.15 }
    in_a[i] = x
    in_b[i] = x
    drift[i] = if i % 2 == 0 { 0.002 } else { -0.002 }
  }
  for i in 0..<n {
    in_a[i] = a.tick(in_a[i], drift=drift[i])
  }
  b.process_with_drift(in_b.mut_view(start=0, end=37), drift[0:37])
  b.process_with_drift(in_b.mut_view(start=37, end=100), drift[37:100])
  b.process_with_drift(in_b.mut_view(start=100, end=n), drift[100:n])
  for i in 0..<n {
    assert_eq(in_a[i], in_b[i])
  }
}

///|
test "TapeDelay clear, non-finite setter safety, and NaN/Inf firewall" {
  let echo = @dsp.TapeDelay(
    1000.0,
    max_time=0.1,
    time=0.01,
    feedback=0.5,
    tone=400.0,
    low_cut=15.0,
    glide=0.02,
    mix=1.0,
  )
  ignore(echo.tick(1.0))

  // clear() silences immediately in O(1) while preserving knob settings.
  echo.clear()
  assert_true((echo.time() - 0.01).abs() < 1.0e-5)
  assert_eq(echo.feedback(), 0.5)
  assert_eq(echo.mix(), 1.0)
  // No stale sample leaks even after jumping delay time.
  echo.snap_time(0.05)
  for _ in 0..<60 {
    assert_eq(echo.tick(0.0), 0.0)
  }

  // Non-finite real-time setters are ignored without corrupting state.
  let nan : Float = 0.0 / 0.0
  echo
  ..set_time(nan)
  ..snap_time(@float.infinity)
  ..set_feedback(nan)
  ..set_tone(nan)
  ..set_low_cut(nan)
  ..set_glide(nan)
  .set_mix(nan)
  assert_true((echo.time() - 0.05).abs() < 1.0e-5)
  assert_eq(echo.feedback(), 0.5)
  assert_eq(echo.mix(), 1.0)

  // NaN / Inf input or drift triggers firewall, returns 0.0, and recovers cleanly.
  ignore(echo.tick(0.5))
  assert_eq(echo.tick(nan), 0.0)
  assert_eq(echo.tick(0.25, drift=@float.infinity), 0.0)
  echo.set_feedback(0.0)
  echo.snap_time(0.005)
  ignore(echo.tick(0.8))
  for _ in 1..<5 {
    assert_eq(echo.tick(0.0), 0.0)
  }
  assert_true((echo.tick(0.0) - 0.8).abs() < 1.0e-5)
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct TapeScenario {
  init_ms : UInt32
  retarget_ms : UInt32
  feedback_pct : UInt32
  tone_hz : UInt32
  mix_pct : UInt32
  glide_ms : UInt32
  seed : UInt32
}

///|
fn TapeScenario::init_time(self : TapeScenario) -> Float {
  Float::from_int((self.init_ms % 50U).reinterpret_as_int() + 1) / 1000.0
}

///|
fn TapeScenario::retarget_time(self : TapeScenario) -> Float {
  Float::from_int((self.retarget_ms % 50U).reinterpret_as_int() + 1) / 1000.0
}

///|
fn TapeScenario::feedback(self : TapeScenario) -> Float {
  Float::from_int((self.feedback_pct % 125U).reinterpret_as_int()) / 100.0
}

///|
fn TapeScenario::tone(self : TapeScenario) -> Float {
  Float::from_int((self.tone_hz % 1800U).reinterpret_as_int() + 50)
}

///|
fn TapeScenario::mix(self : TapeScenario) -> Float {
  Float::from_int((self.mix_pct % 101U).reinterpret_as_int()) / 100.0
}

///|
fn TapeScenario::glide(self : TapeScenario) -> Float {
  Float::from_int((self.glide_ms % 8U).reinterpret_as_int() * 10) / 1000.0
}

///|
test "TapeDelay QuickCheck: finite and bounded under arbitrary modulation" {
  @cqc.check(
    (s : TapeScenario) => {
      let sr : Float = 4000.0
      let delay = @dsp.TapeDelay(
        sr,
        max_time=0.05,
        time=s.init_time(),
        feedback=s.feedback(),
        tone=s.tone(),
        glide=s.glide(),
        mix=s.mix(),
      )
      let mut state = s.seed
      for i in 0..<256 {
        state = state * 1664525U + 1013904223U
        let sample = Float::from_int(
            (state % 2001U).reinterpret_as_int() - 1000,
          ) /
          500.0
        let drift = Float::from_int(
            ((state >> 16) % 21U).reinterpret_as_int() - 10,
          ) /
          10000.0
        if i == 64 {
          delay.set_time(s.retarget_time())
        }
        let out = delay.tick(sample, drift~)
        if !out.is_finite() || out.abs() > 4.0 {
          return false
        }
      }
      true
    },
    observe=s => {
      [
        @cqc.classify(s.feedback() >= 1.0, "self-oscillation (fb >= 1.0)"),
        @cqc.classify(s.glide() == 0.0, "instant snap (glide == 0)"),
        @cqc.classify(s.retarget_time() > s.init_time(), "upward glide"),
        @cqc.classify(s.retarget_time() < s.init_time(), "downward glide"),
      ]
    },
    count=100,
  )
}

///|
test "TapeDelay mid-glide retargeting never overshoots new target" {
  // Exact reproduction from PR #884 review (both upward and downward).
  let up = @dsp.TapeDelay(48000.0, time=0.1)
  up.set_time(0.4)
  for _ in 0..<1000 {
    ignore(up.tick(0.0))
  }
  let stop_up = up.current_time() + 0.001
  up.set_time(stop_up)
  let target_up = up.time()
  for _ in 0..<4800 {
    ignore(up.tick(0.0))
    assert_true(up.current_time() <= target_up + 1.0e-5)
  }
  assert_true((up.current_time() - target_up).abs() < 1.0e-4)

  // Symmetric downward mid-glide retargeting.
  let down = @dsp.TapeDelay(48000.0, time=0.4)
  down.set_time(0.1)
  for _ in 0..<1000 {
    ignore(down.tick(0.0))
  }
  let stop_down = down.current_time() - 0.001
  down.set_time(stop_down)
  let target_down = down.time()
  for _ in 0..<4800 {
    ignore(down.tick(0.0))
    assert_true(down.current_time() >= target_down - 1.0e-5)
  }
  assert_true((down.current_time() - target_down).abs() < 1.0e-4)
}

///|
test "TapeDelay rejects buffers above 2^23 samples and never stalls at max span" {
  // 50 s at 192 kHz = 9,600,000 samples > 2^23 -> cleanly rejected.
  assert_true(
    (Some(@dsp.TapeDelay(192000.0, max_time=50.0, time=1.0)) catch {
      _ => None
    })
    is None,
  )
  // Near-max buffer (43 s at 192 kHz = 8,256,000 samples < 2^23) glides without stalling.
  let long_delay = @dsp.TapeDelay(192000.0, max_time=43.0, time=1.0)
  long_delay.set_time(43.0)
  for _ in 0..<10000 {
    ignore(long_delay.tick(0.0))
  }
  // Must have advanced substantially past 1.0 s (not stalled at 1.0 s).
  assert_true(long_delay.current_time() > 1.02)
}

///|
test "TapeDelay lengthening glide mid-motion never overshoots target" {
  // Exact reproduction from PR #884 re-review (upward and downward).
  let up = @dsp.TapeDelay(48000.0, time=0.1, glide=0.01)
  up.set_time(0.105)
  for _ in 0..<240 {
    ignore(up.tick(0.0))
  }
  up.set_glide(0.2)
  let target_up = up.time()
  for _ in 0..<24000 {
    ignore(up.tick(0.0))
    assert_true(up.current_time() <= target_up + 1.0e-5)
  }

  let down = @dsp.TapeDelay(48000.0, time=0.105, glide=0.01)
  down.set_time(0.1)
  for _ in 0..<240 {
    ignore(down.tick(0.0))
  }
  down.set_glide(0.2)
  let target_down = down.time()
  for _ in 0..<24000 {
    ignore(down.tick(0.0))
    assert_true(down.current_time() >= target_down - 1.0e-5)
  }
}

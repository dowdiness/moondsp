///|
fn attack_rules() -> Array[(String, AttackRule)] {
  [
    ("issue", AttackRule(past=0, low=0.018, high=0.043, gap_ms=120)),
    ("fast", AttackRule(past=0, low=0.038, high=0.043, gap_ms=80)),
    ("rise", AttackRule(past=1, low=0.003, high=0.015, gap_ms=50)),
    ("relative", relative_rise()),
    // Cross the same two high thresholds with both five-tick history weights.
    ("rise-low", AttackRule(past=1, low=0.003, high=0.006, gap_ms=50)),
    ("relative-high", AttackRule(past=1.5, low=0.003, high=0.015, gap_ms=50)),
  ]
}

///|
test "attack thresholds are strict, a blocked crossing cannot fire late" {
  let d = AttackDetector(attack_rules()[0].1)
  assert_false(d.read(0.043))
  assert_true(d.read(0.044))
  assert_eq(d.interval_ms, 0)
  for _ in 0..<119 {
    assert_false(d.read(0.0))
  }
  assert_false(d.read(0.044)) // exactly 120 ms
  assert_false(d.read(0.044))
  assert_false(d.read(0.018))
  assert_false(d.read(0.044))
  assert_false(d.read(0.017))
  assert_false(d.read(0.043))
  assert_true(d.read(0.044))
  assert_eq(d.interval_ms, 126)
  for _ in 0..<1000 {
    assert_false(d.read(0.0))
  }
  assert_eq(d.interval_ms, 126)
  assert_false(d.read(0.0))
  assert_eq(d.interval_ms, 0)
  assert_true(d.read(0.044))
  assert_eq(d.interval_ms, 0)
  for _ in 0..<1100 {
    assert_false(d.read(0.2))
  }
  d.reset()
  assert_true(d.read(0.044))
}

///|
test "five completed observations are history, including startup and reset" {
  let d = AttackDetector(relative_rise())
  for _ in 0..<2 {
    for _ in 0..<5 {
      assert_false(d.read(0.005))
    }
    assert_false(d.read(0.013)) // 0.013 - 1.5 * 0.005 < 0.006
    assert_true(d.read(0.014))
    d.reset()
  }
}

///|
/// Calibration only. No allocation or matching in the sample loop.
priv struct AttackReadings {
  at : FixedArray[Int32]
  level : FixedArray[Double]
  pulse : FixedArray[Bool]
  interval : FixedArray[Int32]
}

///|
fn detect_attacks(
  rate : Int32,
  input : FixedArray[Float],
  rule : AttackRule,
  sizes : Array[Int32],
  gain~ : Float = 1.0,
) -> AttackReadings raise {
  guard sizes.all(s => s >= 0) && sizes.any(s => s > 0) else {
    fail("invalid detector partition")
  }
  let meter = ControlMeter(rate, 0)
  let d = AttackDetector(rule)
  let count = (input.length().to_int64() * 1000 / rate.to_int64()).to_int()
  let t : AttackReadings = {
    at: FixedArray::make(count, -1),
    level: FixedArray::make(count, -1.0),
    pulse: FixedArray::make(count, false),
    interval: FixedArray::make(count, -1),
  }
  let mut start = 0
  let mut k = 0
  for i = 0; start < input.length(); i = (i + 1) % sizes.length() {
    let end = (start + sizes[i]).min(input.length())
    for n in start..<end {
      if meter.observe(input[n] * gain) {
        t.at[k] = n
        t.level[k] = meter.rms()
        t.pulse[k] = d.read(t.level[k])
        t.interval[k] = d.interval_ms
        k += 1
      }
    }
    start = end
  }
  assert_eq(k, count)
  t
}

///|
/// Independent offline reader. Index the complete RMS record directly and
/// remember the last two threshold regions instead of an arm or countdown.
priv struct AttackHistory {
  mut below : Int32
  mut above : Int32
  mut previous : Int32
  mut interval : Int32
}

///|
fn AttackHistory::AttackHistory() -> AttackHistory {
  { below: -1, above: -2, previous: -2000, interval: 0, }
}

///|
fn AttackHistory::crossing(
  h : AttackHistory,
  levels : FixedArray[Double],
  k : Int32,
  rule : AttackRule,
) -> Bool {
  let old = if k < 5 { 0.0 } else { levels[k - 5] }
  let high = levels[k] > rule.high + rule.past * old
  let fire = high && h.below > h.above && k - h.previous > rule.gap_ms
  if high {
    h.above = k
  } else if levels[k] < rule.low + rule.past * old {
    h.below = k
  }
  if k - h.previous > 1000 {
    h.interval = 0
  } else if fire {
    h.interval = k - h.previous
  }
  if fire {
    h.previous = k
  }
  fire
}

///|
fn check_attacks(
  rate : Int32,
  input : FixedArray[Float],
  rule : AttackRule,
  t : AttackReadings,
  label : String,
) -> Unit raise {
  let levels = FixedArray::make(t.at.length(), 0.0)
  let alpha = 125.0 / rate.to_double()
  let mut power = 0.0
  let h = AttackHistory()
  // Tick i ends at ceil(i * rate / 1000) - 1. Use the input end as a sentinel.
  let read_frame = (tick : Int32) => {
    let frame = (tick.to_int64() * rate.to_int64() - 1) / 1000
    frame.min(input.length().to_int64()).to_int()
  }
  let mut next_read = read_frame(1)
  let mut k = 0
  for n, x in input {
    let y = x.to_double()
    power = (1.0 - alpha) * power + alpha * (y * y)
    if n == next_read {
      levels[k] = power.sqrt()
      let fire = h.crossing(levels, k, rule)
      let interval = h.interval
      guard t.at[k] == n &&
        (t.level[k] - levels[k]).abs() < 1.0e-13 &&
        t.pulse[k] == fire &&
        t.interval[k] == interval else {
        fail(
          "\{label} frame \{n} expected \{levels[k]} pulse \{fire} interval \{interval}, got \{t.at[k]} \{t.level[k]} \{t.pulse[k]} \{t.interval[k]}",
        )
      }
      k += 1
      next_read = read_frame(k + 1)
    }
  }
  assert_eq(k, t.at.length())
}

///|
fn AttackReadings::frames(t : AttackReadings) -> Array[Int32] {
  [
    for k, n in t.at if t.pulse[k] => n
  ]
}

///|
test "two impulses exactly 250 ms apart at both rates, uneven blocks and timeout" {
  for fs in [44100, 48000] {
    let samples = FixedArray::make(fs * 2 + 17, 0.0F)
    samples[0] = 1.0F
    samples[fs / 4] = -1.0F
    for (name, rule) in attack_rules() {
      let single = detect_attacks(fs, samples, rule, [1])
      check_attacks(fs, samples, rule, single, "\{fs} \{name}")
      let first = (fs - 1) / 1000
      assert_eq(single.frames(), [first, fs / 4 + first])
      assert_eq(single.interval[250], 250)
      assert_eq(single.interval[1250], 250)
      assert_eq(single.interval[1251], 0)
      for sizes in [[64], [128], [480], [0, 31, 512, 79, 1, 131]] {
        let blocks = detect_attacks(fs, samples, rule, sizes)
        assert_eq(blocks.at, single.at)
        assert_eq(blocks.level, single.level)
        assert_eq(blocks.pulse, single.pulse)
        assert_eq(blocks.interval, single.interval)
      }
    }
  }
}

///|
/// Ground truth is the excitation frame, never an input to the meter.
/// These are prepared offline, independently of the two listening scores.
priv struct AttackStimulus {
  name : String
  audio : FixedArray[Float]
  hits : Array[Int32]
}

///|
fn attack_stimuli(fs : Int32) -> Array[AttackStimulus] {
  let samples = fs * 2 + 17
  let blank = () => FixedArray::make(samples, 0.0F)
  let impulse = blank()
  impulse[0] = 1.0F
  let tone = blank()
  let bed = blank()
  let noise = @dsp.Noise(670U)
  for n in 0..<samples {
    let time = n.to_double() / fs.to_double()
    tone[n] = Float::from_double(0.3 * @math.sin(880.0 * @math.PI * time))
    bed[n] = noise.tick() * 0.012F
  }
  let cases : Array[AttackStimulus] = [
    { name: "silence", audio: blank(), hits: [], },
    { name: "impulse", audio: impulse, hits: [0], },
    { name: "sustain", audio: tone, hits: [0], },
    { name: "noise", audio: bed, hits: [], },
  ]
  // Twelve sixteenths at each tempo. The long ring overlaps quieter hits.
  for bpm in [90, 120, 180] {
    let hits = [ for k in 0..<12 => 13 + k * fs * 15 / bpm ]
    let levels = [0.56, 0.07, 0.21, 0.35]
    for long in [false, true] {
      let audio = blank()
      let tau = if long { 0.11 } else { 0.018 }
      let kind = if long { "ring" } else { "short" }
      for i, start in hits {
        let hz = if i % 2 == 0 { 227.0 } else { 701.0 }
        for n in start..<(start + fs / 2).min(samples) {
          let t = (n - start).to_double() / fs.to_double()
          audio[n] += Float::from_double(
            levels[i % 4] *
            @math.exp(-t / tau) *
            @math.sin(2.0 * @math.PI * hz * t),
          )
        }
      }
      cases.push({ name: "\{kind}-\{bpm}", audio, hits, })
    }
  }
  let flams = blank()
  let hits = [ for ms in [30, 65, 161, 303, 373] => ms * fs / 1000 ]
  for i in hits {
    flams[i] = 1.0F
  }
  cases.push({ name: "flams", audio: flams, hits, })
  cases
}

///|
test "dry detectors match a separate RMS and threshold history on held-out signals" {
  for fs in [44100, 48000] {
    for s in attack_stimuli(fs) {
      for (name, rule) in attack_rules() {
        let t = detect_attacks(fs, s.audio, rule, [31, 512, 79, 1, 0, 131])
        check_attacks(fs, s.audio, rule, t, "\{name} \{fs} \{s.name}")
        match s.name {
          "silence" | "noise" => assert_eq(t.frames(), [])
          "impulse" => assert_eq(t.frames(), [(fs - 1) / 1000])
          "sustain" => assert_eq(t.frames().length(), 1)
          "flams" if name == "relative" => assert_eq(t.frames().length(), 4)
          "short-180" if name == "relative" => {
            let frames = t.frames()
            assert_eq(frames.length(), s.hits.length())
            for i, n in frames {
              assert_true(n >= s.hits[i] && n - s.hits[i] < fs / 100)
            }
          }
          _ => ()
        }
      }
    }
  }
}

///|
fn groove_inputs(club : Bool, edit : Bool) -> Array[AttackStimulus] {
  let g = Groove(club~, edit~)
  let t = play_groove(g)
  let piece = if club { "night" } else { "ripple" }
  let version = if edit { "edit" } else { "plain" }
  [
    {
      name: "\{piece}-\{version}-A",
      audio: t.a,
      hits: [
        for i, n in t.heads if g.bass[i] != 0 => n
      ],
    },
    {
      name: "\{piece}-\{version}-B",
      audio: t.b,
      hits: [
        for i, n in t.bars if g.metal[i] != 0 => n
      ],
    },
  ]
}

///|
/// The 48 kHz groove fixtures have at least 25 ms between strikes.
fn check_groove_attacks(s : AttackStimulus, t : AttackReadings) -> Unit raise {
  let frames = t.frames()
  assert_eq(frames.length(), s.hits.length())
  for i, n in frames {
    guard n >= s.hits[i] && n - s.hits[i] <= 1200 else {
      fail("\{s.name} strike \{i} at \{s.hits[i]}, detected at \{n}")
    }
  }
}

///|
test "Night and Ripple expose level sensitivity, including quiet metal replies" {
  let rules = attack_rules()
  let mut strikes = 0
  let mut issue = 0
  let mut fast = 0
  for club in [false, true] {
    for edit in [false, true] {
      let s = groove_inputs(club, edit)[1]
      strikes += s.hits.length()
      let count = (i, gain) => {
        let t = detect_attacks(48000, s.audio, rules[i].1, [128], gain~)
        t.frames().length()
      }
      issue += count(0, 1.0F)
      fast += count(1, 0.5F)
      check_groove_attacks(s, detect_attacks(48000, s.audio, rules[1].1, [128]))
      for gain in [0.25F, 0.5F, 1.0F, 2.0F] {
        let t = detect_attacks(48000, s.audio, relative_rise(), [480], gain~)
        check_groove_attacks(s, t)
      }
    }
  }
  assert_eq(strikes, 220)
  assert_eq(issue, 162)
  assert_eq(fast, 178)
}

///|
test "reset the dry meter between reads and forget the previous gap and tail" {
  for fs in [44100, 48000] {
    let meter = ControlMeter(fs, 0)
    let d = AttackDetector(relative_rise())
    for n in 0..<(fs / 4 + 73) {
      if meter.observe(if n == 0 || n == fs / 4 { 1.0F } else { 0.0F }) {
        ignore(d.read(meter.rms()))
      }
    }
    assert_eq(d.interval_ms, 250)
    meter.reset()
    d.reset()
    assert_eq(d.interval_ms, 0)
    assert_eq(d.age_ms, -1)
    assert_eq(d.write, 0)
    let other = ControlMeter(fs, 0)
    let fresh = AttackDetector(relative_rise())
    for n in 0..<fs {
      let x = if n % 7891 == 0 { 1.0F } else { 0.0F }
      let ready = meter.observe(x)
      assert_eq(ready, other.observe(x))
      if ready {
        assert_eq(meter.rms(), other.rms())
        assert_eq(d.read(meter.rms()), fresh.read(other.rms()))
        assert_eq(d.interval_ms, fresh.interval_ms)
        assert_eq(d.levels, fresh.levels)
      }
    }
  }
}

///|
/// Separate the effect of the threshold on quiet metal from the effect of
/// the history weight on the bass tail. Both trials use the same score.
test "lowering the rise threshold alone keeps soft bells but retriggers the bass" {
  let signals = groove_inputs(true, false)
  let bass = signals[0]
  let metal = signals[1]
  for (name, rule) in attack_rules() {
    let (clean_bass, all_bells) = match name {
      "rise" => (false, false)
      "rise-low" => (false, true)
      "relative" => (true, true)
      "relative-high" => (true, false)
      _ => continue
    }
    let a = detect_attacks(48000, bass.audio, rule, [128])
    let b = detect_attacks(48000, metal.audio, rule, [128], gain=0.25)
    if clean_bass {
      check_groove_attacks(bass, a)
    } else {
      assert_true(a.frames().length() > bass.hits.length())
    }
    if all_bells {
      check_groove_attacks(metal, b)
    } else {
      assert_true(b.frames().length() < metal.hits.length())
    }
  }
}

///|
test "the 1 kHz trace preserves the last two attacks after 2,147,483 frames" {
  for (fs, seconds) in [(48000, 45), (44100, 50)] {
    // Both impulses fall beyond the Int32 limit for frames * 1000.
    let samples = FixedArray::make(fs * seconds, 0.0F)
    let last = samples.length() - 1
    samples[last - fs / 4] = 1.0F
    samples[last] = -1.0F
    let rule = relative_rise()
    let t = detect_attacks(fs, samples, rule, [31, 512, 79, 1, 131])
    assert_eq(t.at.length(), seconds * 1000)
    assert_eq(t.frames(), [last - fs / 4, last])
    assert_eq(t.interval[seconds * 1000 - 1], 250)
    check_attacks(fs, samples, rule, t, "\{fs} Hz, \{seconds} s")
  }
}

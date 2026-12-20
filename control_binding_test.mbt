///|
#derive(Debug)
priv struct LiveBindingCount(Int32)

///|
impl @cqc.Arbitrary for LiveBindingCount with fn arbitrary(size, rs) {
  LiveBindingCount(@cqc.int_range(0, 2, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for LiveBindingCount with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0).map(v => LiveBindingCount(v))
}

///|
#derive(Debug)
priv struct PositiveStageCount(Int32)

///|
impl @cqc.Arbitrary for PositiveStageCount with fn arbitrary(size, rs) {
  PositiveStageCount(@cqc.int_range(1, 5, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for PositiveStageCount with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= 1)
  .map(v => PositiveStageCount(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OrphanBindingCase {
  live : LiveBindingCount
  orphans : PositiveStageCount
}

///|
test "build: a binding on a node optimize_graph eliminated returns the first one's OrphanBinding" {
  @cqc.check(
    (c : OrphanBindingCase) => {
      let live_bindings = c.live.0
      let orphan_count = c.orphans.0
      let result : Result[@moondsp.Patch[String], @moondsp.PatchError] = Ok(
        @moondsp.Patch::build(p => {
          let mut live = p.oscillator(p.constant(440.0), waveform=Sine)
          for i in 0..<live_bindings {
            live = live.gain(p.bind("live_\{i}", default=0.5))
          }
          let mut dead = p.oscillator(p.constant(880.0), waveform=Sine)
          for j in 0..<orphan_count {
            dead = dead.gain(p.bind("orphan_\{j}", default=0.5))
          }
          let _ = dead
          live.gain(0.3)
        }),
      ) catch {
        e => Err(e)
      }
      assert_true(
        result is Err(@moondsp.PatchError::OrphanBinding(binding=idx, ..)) &&
        idx == live_bindings,
      )
      true
    },
    observe=c => [@cqc.classify(c.live.0 == 0, "no live bindings")],
    count=40,
  )
}

///|
test "build: invalid scale takes precedence over OrphanBinding" {
  let bad_scale : Result[@moondsp.Patch[String], @moondsp.PatchError] = Ok(
    @moondsp.Patch::build(p => {
      let _ = p
        .oscillator(p.constant(880.0), waveform=Sine)
        .gain(p.bind("k", default=0.5, scale=0.0))
      p.oscillator(p.param("k", default=440.0), waveform=Sine).gain(0.3)
    }),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_scale is Err(@moondsp.PatchError::InvalidScale(binding=0)))
}

///|
test "build: constant-fed source and Gain bindings remain valid" {
  @cqc.check(
    (gain_stages : PositiveStageCount) => {
      let n = gain_stages.0
      let patch : @moondsp.Patch[String] = @moondsp.Patch::build(p => {
        let mut sig = p.param("base", default=1.0)
        for i in 0..<n {
          sig = sig.gain(p.bind("gain_\{i}", default=0.3))
        }
        sig
      })
      @debug.assert_eq(patch.bindings().length(), 1 + n)
      true
    },
    count=40,
  )
}

///|
test "an empty map builds on any template and binds nothing" {
  let patch : @moondsp.Patch[String] = @moondsp.Patch::build(p => {
    let osc = p.oscillator(p.constant(440.0), waveform=Sine)
    let _ = p.oscillator(p.constant(880.0), waveform=Sine)
    osc.gain(0.3)
  })
  @debug.assert_eq(patch.bindings().length(), 0)
}

///|
test "binding defaults belong to each validated template" {
  let original = (
    @moondsp.Patch::build(p => {
      p.oscillator(p.param("note", default=440.0), waveform=Sine)
    }) : @moondsp.Patch[String]).bindings()
  let changed = (
    @moondsp.Patch::build(p => {
      p.oscillator(p.param("note", default=880.0), waveform=Sine)
    }) : @moondsp.Patch[String]).bindings()
  assert_eq(original.default_value("note"), Some(440.0))
  assert_eq(changed.default_value("note"), Some(880.0))
  assert_eq(original.default_value("missing"), None)
}

///|
test "bindings convert score units and report defaults" {
  let map = (
    @moondsp.Patch::build(p => {
      let osc = p.oscillator(
        p.param("note", default=440.0, unit=MidiToHz),
        waveform=Sine,
      )
      let env = p.adsr(
        attack=p.bind("attack", default=0.005),
        decay=0.01,
        sustain=1.0,
        release=0.05,
      )
      osc.shaped_by(env)
    }) : @moondsp.Patch[String]).bindings()
  // A graph target converts score units: 440 × 2^((60 − 69) / 12).
  guard map.bindings("note").unwrap()[0] is Param(_, unit~, scale~) else {
    fail("expected the oscillator's frequency")
  }
  assert_true((unit.convert(60.0) * scale - 261.6255653006).abs() < 0.000001)
  // Defaults read back in score units: 440 Hz is MIDI 69.
  assert_true((map.default_value("note").unwrap() - 69.0).abs() < 0.000000001)
  @debug.assert_eq(map.default_value("attack"), Some(0.005))
}

///|
test "one key drives several targets, each at its own scale" {
  let map = (
    @moondsp.Patch::build(p => {
      let osc = p.oscillator(
        p.param("note", default=220.0, unit=MidiToHz),
        waveform=Sine,
      )
      let osc2 = p.oscillator(
        p.param("note", default=440.0, unit=MidiToHz, scale=1.5),
        waveform=Sine,
      )
      osc + osc2
    }) : @moondsp.Patch[String]).bindings()
  let note = map.bindings("note").unwrap()
  @debug.assert_eq(note.length(), 2)
  guard note[0] is Param(_, unit~, scale~) else {
    fail("expected the first oscillator's frequency")
  }
  @debug.assert_eq(unit.convert(69.0) * scale, 440.0)
  guard note[1] is Param(param, unit=MidiToHz, scale=1.5) &&
    param.param() is Value else {
    fail("expected the second oscillator's frequency at scale 1.5")
  }
  @debug.assert_eq(@moondsp.ControlUnit::MidiToHz.convert(69.0) * 1.5, 660.0)
  @debug.assert_eq(map.bindings("missing"), None)
  // The default reads back from the first binding: 220 Hz is MIDI 57.
  assert_true((map.default_value("note").unwrap() - 57.0).abs() < 0.000000001)
}

///|
test "a scale must be finite and non-zero, and divides the default" {
  let with_scale = (scale : Double) => {
    let r : Result[@moondsp.Patch[String], @moondsp.PatchError] = Ok(
      @moondsp.Patch::build(p => {
        p.oscillator(p.param("freq", default=440.0, scale~), waveform=Sine)
      }),
    ) catch {
      e => Err(e)
    }
    r.map(p => p.bindings())
  }
  for scale in [0.0, 0.0 / 0.0, 1.0 / 0.0] {
    @debug.assert_eq(
      with_scale(scale),
      Err(@moondsp.PatchError::InvalidScale(binding=0)),
    )
  }
  // 440 Hz at scale 4 is 110 in score units; a negative scale is allowed.
  @debug.assert_eq(with_scale(4.0).unwrap().default_value("freq"), Some(110.0))
  @debug.assert_eq(
    with_scale(-2.0).unwrap().default_value("freq"),
    Some(-220.0),
  )
}

///|
/// When an envelope's gate opens and closes, as block indices, and how long
/// its release lasts.
priv struct FinishedGate {
  open : Int32?
  close : Int32?
  release : Double
}

///|
fn FinishedGate::idle_after(self : FinishedGate, block : Int32) -> Bool {
  match (self.open, self.close) {
    (None, _) => true
    (Some(open), _) if open > block => true
    (Some(_), Some(close)) => close <= block && self.release == 0.0
    (Some(_), None) => false
  }
}

///|
fn finished_gate(gen : ChannelsGen, blocks : Int32) -> FinishedGate {
  let open = match gen.next(blocks + 1) {
    0 => None
    n => Some(n - 1)
  }
  let close = match open {
    Some(at) if at + 1 < blocks && gen.next(3) != 0 =>
      Some(at + 1 + gen.next(blocks - at - 1))
    _ => None
  }
  { open, close, release: if gen.next(2) == 0 { 0.0 } else { 10.0 }, }
}

///|
/// Two enveloped unit signals at random amounts, some inaudible, mixed with
/// a bound constant "level", each envelope gated by `Gate(name)`.
fn finished_patch(
  gen : ChannelsGen,
  gates : Array[FinishedGate],
) -> @graph.Patch[Ctl] raise {
  let attacks = Array::makei(gates.length(), _ => [0.0, 0.001][gen.next(2)])
  let decays = Array::makei(gates.length(), _ => [0.0, 0.001][gen.next(2)])
  let sustains = Array::makei(gates.length(), i => {
    if gates[i].release > 0.0 {
      0.5
    } else {
      [0.0, 0.5][gen.next(2)]
    }
  })
  let levels = Array::makei(gates.length(), _ => {
    [0.0, 0.00005, 1.0][gen.next(3)]
  })
  @graph.Patch::build(p => {
    let one = p.constant(1.0)
    let level = p.param(Ctl::Param("level", Value), default=0.0)
    let g0 = p.gate(Ctl::Gate("env0"))
    let env0 = p.adsr(
      gate=g0,
      attack=attacks[0],
      decay=decays[0],
      sustain=sustains[0],
      release=gates[0].release,
    )
    let shaped0 = one.shaped_by(env0, level=levels[0])
    let g1 = p.gate(Ctl::Gate("env1"))
    let env1 = p.adsr(
      gate=g1,
      attack=attacks[1],
      decay=decays[1],
      sustain=sustains[1],
      release=gates[1].release,
    )
    let shaped1 = one.shaped_by(env1, level=levels[1])
    level + (shaped0 + shaped1)
  })
}

///|
/// Mix full and partial reads, with an audible block in between.
/// Check against a sample-wise count of the quiet frames.
fn voice_finishes_when_idle_and_quiet(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let cut = 1 + gen.next(63)
  let lengths = [64, 64, cut, 64 - cut, 1 + gen.next(63)]
  let gates = Array::makei(2, _ => finished_gate(gen, lengths.length()))
  let patch = finished_patch(gen, gates)
  let dsp = @graph.PatchRuntime(patch, ctx)
  let quiet = [0.0, 0.00005, -0.00005, 0.0001, -0.0001, 0.0002, -0.0002, 0.8]
  let mut quiet_frames = 0
  for block, length in lengths {
    let level = if block == 1 { 0.8 } else { quiet[gen.next(quiet.length())] }
    guard dsp.set(Ctl::Param("level", Value), level) is Applied else {
      return false
    }
    for index, gate in gates {
      let open = if gate.open == Some(block) {
        Some(1.0)
      } else if gate.close == Some(block) {
        Some(0.0)
      } else {
        None
      }
      if open is Some(value) {
        guard dsp.set_gate(Ctl::Gate("env\{index}"), value == 1.0) is Applied else {
          return false
        }
      }
    }
    ignore(dsp.process_frames(length))
    let out = dsp.output().left()
    for i in 0..<length {
      quiet_frames = if out[i].abs() <= 0.0001 { quiet_frames + 1 } else { 0 }
    }
    let idle = gates.iter().all(gate => gate.idle_after(block))
    guard dsp.has_finished() == (idle && quiet_frames >= ctx.block_size()) else {
      return false
    }
  }
  true
}

///|
test "prop: a voice needs idle envelopes and a full block of consecutive silence" {
  @qc.quick_check_fn(
    seed => voice_finishes_when_idle_and_quiet(seed) catch { _ => false },
    max_success=500,
  )
}

///|
#derive(Debug)
priv struct SilenceBlockSize(Int32)

///|
impl @cqc.Arbitrary for SilenceBlockSize with fn arbitrary(size, rs) {
  SilenceBlockSize(@cqc.int_range(4, 32, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SilenceBlockSize with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 4)
  .filter(d => d >= 0)
  .map(d => SilenceBlockSize(4 + d))
}

///|
#derive(Debug)
priv struct SilenceAmp(Double)

///|
impl @cqc.Arbitrary for SilenceAmp with fn arbitrary(size, rs) {
  SilenceAmp(
    @cqc.int_range(1, 9, inclusive=true)
    .map(a => a.to_double() * 0.1)
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for SilenceAmp with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 0.1)
  .filter(d => d >= 0.0)
  .map(d => SilenceAmp(0.1 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct SilenceChannelCase {
  block_size : SilenceBlockSize
  pan_right : Bool
  amp : SilenceAmp
}

///|
test "silence covers both channels, excludes padding, and starts over on reset" {
  let level = Ctl::Param("level", Value)
  @cqc.check(
    (c : SilenceChannelCase) => {
      let block_size = c.block_size.0
      let pan_val = if c.pan_right { 1.0 } else { -1.0 }
      let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size~)
      let patch = @graph.Patch::build_stereo(p => {
        p.param(level, default=0.0).pan(pan_val)
      })
      let voice = @graph.PatchRuntime(patch, ctx)
      assert_true(voice.process_frames(block_size - 1))
      assert_false(voice.has_finished())
      assert_true(voice.set(level, c.amp.0) is Applied)
      assert_true(voice.process_frames(1))
      if c.pan_right {
        assert_eq(voice.output().left()[0], 0.0)
        assert_true(voice.output().right()[0] > 0.0)
      } else {
        assert_true(voice.output().left()[0] > 0.0)
        assert_eq(voice.output().right()[0], 0.0)
      }
      assert_true(voice.set(level, 0.0) is Applied)
      assert_true(voice.process_frames(block_size - 1))
      assert_false(voice.has_finished())
      assert_true(voice.process_frames(1))
      assert_true(voice.has_finished())
      voice.reset()
      assert_true(voice.process_frames(1))
      assert_false(voice.has_finished())
      assert_true(voice.process_frames(block_size - 1))
      assert_true(voice.has_finished())
      true
    },
    observe=c => {
      [
        @cqc.classify(c.pan_right, "right-panned"),
        @cqc.classify(!c.pan_right, "left-panned"),
        @cqc.classify(c.block_size.0 <= 8, "small block <= 8"),
      ]
    },
    count=40,
  )
}

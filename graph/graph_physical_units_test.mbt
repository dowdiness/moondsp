///|
/// A constant delayed at a random sample rate and block size, its value and
/// delay time set between blocks: each output sample is the input
/// round(delay × rate) samples earlier, silence before the first.
fn delay_counts_seconds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let rate = gen.between(8000.0, 96000.0)
  let size = 1 + gen.next(128)
  let max_delay = gen.between(0.0005, 0.01)
  let mut level = gen.between(-1.0, 1.0)
  let mut delay = gen.between(0.0, max_delay)
  let ctx = DspContext(sample_rate=SampleRate(rate), block_size=size)
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    p
    .param(Ctl::Param("one", Value), default=level)
    .delay(
      max_delay~,
      delay~,
      delay_bind=@graph.ParamBind(Ctl::Param("late", DelayTime)),
    )
  })
  let rig = dsp_rig(@graph.PatchRuntime(patch, ctx), ctx)
  let history = []
  for _ in 0..<6 {
    if gen.next(2) == 0 {
      level = gen.between(-1.0, 1.0)
      guard (rig.set)(Param("one", Value), level) is Applied else {
        return false
      }
    }
    if gen.next(2) == 0 {
      delay = gen.between(0.0, max_delay)
      guard (rig.set)(Param("late", DelayTime), delay) is Applied else {
        return false
      }
    }
    let shift = (delay * rate).round().to_int()
    for sample in (rig.block)() {
      history.push(Float::from_double(level))
      let at = history.length() - 1 - shift
      let expected = if at >= 0 { history[at].to_double() } else { 0.0 }
      guard sample == expected else { return false }
    }
  }
  true
}

///|
test "prop: a delay time is seconds at every sample rate, authored or set" {
  @qc.quick_check_fn(
    seed => delay_counts_seconds(seed) catch { _ => false },
    max_success=200,
  )
}

///|
/// A gated envelope at a random sample rate and block size rises over
/// ⌈attack × rate⌉ samples along the line from 0, reaching 1 on the last of
/// them, then holds its full sustain.
fn attack_counts_seconds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let rate = gen.between(8000.0, 96000.0)
  let size = 1 + gen.next(128)
  let attack = gen.between(0.0005, 0.01)
  let ctx = DspContext(sample_rate=SampleRate(rate), block_size=size)
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    let gate = p.gate(Ctl::Gate("env"))
    p.adsr(gate~, attack~, decay=0.0, sustain=1.0, release=0.1)
  })
  let rig = dsp_rig(@graph.PatchRuntime(patch, ctx), ctx)
  guard (rig.set)(Gate("env"), 1.0) is Applied else { return false }
  let length = @math.ceil(attack * rate)
  let samples = blocks_of(rig.block, 1 + (length + 2.0).to_int() / size)
  for index, sample in samples {
    let rise = (index + 1).to_double()
    guard (rise < length && (sample - rise / length).abs() <= 1.0e-6) ||
      (rise >= length && sample == 1.0) else {
      return false
    }
  }
  true
}

///|
test "prop: an envelope's attack is seconds at every sample rate" {
  @qc.quick_check_fn(
    seed => attack_counts_seconds(seed) catch { _ => false },
    max_success=200,
  )
}

///|
fn channels_context() -> DspContext raise {
  DspContext(sample_rate=SampleRate(48000.0), block_size=64)
}

///|
priv struct ChannelsGen {
  mut state : UInt32
}

///|
fn ChannelsGen::ChannelsGen(seed : Int32) -> ChannelsGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn ChannelsGen::next(self : ChannelsGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn ChannelsGen::between(
  self : ChannelsGen,
  low : Double,
  high : Double,
) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
fn channels_stage(gen : ChannelsGen, input : String) -> @graph.DspNode {
  match gen.next(4) {
    0 => @graph.DspNode::gain(input, gen.between(0.1, 2.0))
    1 =>
      @graph.DspNode::biquad(
        input~,
        mode=match gen.next(3) {
          0 => LowPass
          1 => HighPass
          _ => BandPass
        },
        cutoff_hz=gen.between(100.0, 8000.0),
        q=gen.between(0.5, 2.0),
      )
    2 =>
      @graph.DspNode::delay(
        input~,
        max_delay=0.01,
        delay=gen.next(481).to_double() / 48000.0,
      )
    // Above any signal here, so the clip is linear.
    _ => @graph.DspNode::clip(input, 64.0)
  }
}

///|
fn channel_keeping_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let position = gen.between(-1.0, 1.0)
  let stages = Array::makei(1 + gen.next(6), _ => gen.next(1 << 30))
  fn chain(
    head : Array[(String, @graph.DspNode)],
    from : String,
  ) -> @graph.GraphDocument raise {
    let entries = head.copy()
    let mut previous = from
    for index, stage in stages {
      let name = "s\{index}"
      entries.push((name, channels_stage(ChannelsGen(stage), previous)))
      previous = name
    }
    entries.push(("out", @graph.DspNode::output(previous)))
    @graph.GraphDocument::of(entries)
  }
  let osc = ("osc", @graph.DspNode::oscillator(Saw, 220.0))
  let ctx = channels_context()
  let mono = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze(chain([osc], "osc")),
    ctx,
  ).unwrap()
  let stereo = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze(
      chain([osc, ("pan", @graph.DspNode::pan("osc", position))], "pan"),
    ),
    ctx,
  ).unwrap()
  let left_gain = @dsp.pan_left_gain(position)
  let right_gain = @dsp.pan_right_gain(position)
  let out = AudioBuffer::filled(64)
  let left = AudioBuffer::filled(64)
  let right = AudioBuffer::filled(64)
  for _ in 0..<12 {
    mono.process(ctx, out)
    stereo.process(ctx, left, right)
    for i in 0..<64 {
      let tolerance = 0.000000001 * (1.0 + out.get(i).abs())
      if (left.get(i) - out.get(i) * left_gain).abs() > tolerance ||
        (right.get(i) - out.get(i) * right_gain).abs() > tolerance {
        return false
      }
    }
  }
  true
}

///|
test "prop: channel-keeping stages act on each channel as on a mono signal" {
  @qc.quick_check_fn(
    seed => channel_keeping_holds(seed) catch { _ => false },
    max_success=100,
  )
}

///|
fn channels_op(
  gen : ChannelsGen,
  input : String,
) -> (@graph.DspNode, @graph.Channels?, @graph.Channels?) {
  match gen.next(4) {
    0 => (@graph.DspNode::gain(input, 0.5), None, None)
    1 => (@graph.DspNode::pan(input, 0.0), Some(Mono), Some(Stereo))
    2 => (@graph.DspNode::stereo_mixdown(input), Some(Stereo), Some(Mono))
    _ => (@graph.DspNode::mix(input, input), Some(Mono), Some(Mono))
  }
}

///|
fn channel_inference_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let entries = [("osc", @graph.DspNode::oscillator(Saw, 220.0))]
  let mut previous = "osc"
  let mut channels : @graph.Channels = Mono
  let mut first : (String, @graph.Channels, @graph.Channels)? = None
  for index in 0..<(1 + gen.next(6)) {
    let name = "n\{index}"
    let (node, needs, gives) = channels_op(gen, previous)
    if needs is Some(need) && need != channels && first is None {
      first = Some((name, need, channels))
    }
    if gives is Some(give) {
      channels = give
    }
    entries.push((name, node))
    previous = name
  }
  entries.push(("out", @graph.DspNode::output(previous)))
  let template = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of(entries),
  )
  let ctx = channels_context()
  fn expected(
    wanted : @graph.Channels,
  ) -> (String, @graph.Channels, @graph.Channels)? {
    match first {
      Some(error) => Some(error)
      None if channels != wanted => Some(("out", wanted, channels))
      None => None
    }
  }
  fn matches(
    result : Result[Unit, @graph.GraphCompileError],
    error : (String, @graph.Channels, @graph.Channels)?,
  ) -> Bool {
    match (result, error) {
      (Ok(_), None) => true
      (Err(WrongChannels(node, need, got)), Some((name, wanted, actual))) =>
        node == name && need == wanted && got == actual
      _ => false
    }
  }
  matches(
    @graph.Dsp::compile_result(template, ctx).map(_ => ()),
    expected(Mono),
  ) &&
  matches(
    @graph.StereoDsp::compile_result(template, ctx).map(_ => ()),
    expected(Stereo),
  )
}

///|
test "prop: compile infers each signal's channel count and names the first node that gets the wrong one" {
  @qc.quick_check_fn(
    seed => channel_inference_holds(seed) catch { _ => false },
    max_success=200,
  )
}

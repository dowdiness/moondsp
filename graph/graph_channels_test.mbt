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
    _ => @graph.DspNode::clip(input, gen.between(0.05, 1.0))
  }
}

///|
/// Each channel after a pan sounds as the mono chain fed the oscillator
/// scaled by that channel's pan gain, and a mixdown of the channels as their
/// mean.
fn channel_keeping_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let position = gen.between(-1.0, 1.0)
  let stages = Array::makei(gen.next(7), _ => gen.next(1 << 30))
  let mixed_down = gen.next(2) == 0
  fn chain(
    head : @graph.DspNode,
    mixdown : Bool,
  ) -> @graph.GraphDocument raise {
    let entries = [
      ("osc", @graph.DspNode::oscillator(Saw, 220.0)),
      ("head", head),
    ]
    let mut previous = "head"
    for index, stage in stages {
      let name = "s\{index}"
      entries.push((name, channels_stage(ChannelsGen(stage), previous)))
      previous = name
    }
    if mixdown {
      entries.push(("down", @graph.DspNode::stereo_mixdown(previous)))
      previous = "down"
    }
    entries.push(("out", @graph.DspNode::output(previous)))
    @graph.GraphDocument::of(entries)
  }
  let ctx = channels_context()
  let channel = gain => {
    @graph.Dsp::compile(
      controlled(chain(@graph.DspNode::gain("osc", gain), false)),
      ctx,
    )
  }
  let left_mono = channel(@dsp.pan_left_gain(position))
  let right_mono = channel(@dsp.pan_right_gain(position))
  let panned = chain(@graph.DspNode::pan("osc", position), mixed_down)
  let dsp = @graph.Dsp::compile(controlled(panned), ctx)
  let left = AudioBuffer::filled(64)
  let right = if mixed_down { left } else { AudioBuffer::filled(64) }
  let outputs : FixedArray[AudioBuffer] = if mixed_down {
    [left]
  } else {
    [left, right]
  }
  let left_ref = AudioBuffer::filled(64)
  let right_ref = AudioBuffer::filled(64)
  let left_refs : FixedArray[AudioBuffer] = [left_ref]
  let right_refs : FixedArray[AudioBuffer] = [right_ref]
  for _ in 0..<12 {
    left_mono.process(ctx, left_refs)
    right_mono.process(ctx, right_refs)
    dsp.process(ctx, outputs)
    for i in 0..<64 {
      let (want_left, want_right) = if mixed_down {
        let mean = (left_ref.get(i) + right_ref.get(i)) * 0.5
        (mean, mean)
      } else {
        (left_ref.get(i), right_ref.get(i))
      }
      if (left.get(i) - want_left).abs() > 0.000000001 * (1.0 + want_left.abs()) ||
        (right.get(i) - want_right).abs() >
        0.000000001 * (1.0 + want_right.abs()) {
        return false
      }
    }
  }
  true
}

///|
test "prop: each channel after a pan sounds as its own mono chain, and a mixdown as their mean" {
  @qc.quick_check_fn(
    seed => channel_keeping_holds(seed) catch { _ => false },
    max_success=100,
  )
}

///|
priv enum ChannelsOp {
  Keep
  Pan
  MixDown
  EnvelopeGain
  Mul
  /// Mixed with the oscillator, or fed back from the given later node.
  Mix(Int32?)
}

///|
fn channels_name(index : Int32) -> String {
  if index < 0 {
    "osc"
  } else {
    "n\{index}"
  }
}

///|
fn channel_inference_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let count = gen.next(7)
  let ops = Array::makei(count, index => {
    match gen.next(6) {
      0 => Keep
      1 => Pan
      2 => MixDown
      3 => EnvelopeGain
      4 => Mul
      _ =>
        Mix(
          if index + 1 < count && gen.next(2) == 0 {
            Some(index + 1 + gen.next(count - index - 1))
          } else {
            None
          },
        )
    }
  })
  // No op's output count depends on its second input, so a forward pass
  // gives every node's count, feedback sources included.
  let channels : Array[@graph.Channels] = []
  for index, op in ops {
    let input : @graph.Channels = if index == 0 {
      Mono
    } else {
      channels[index - 1]
    }
    channels.push(
      match op {
        Keep => input
        Pan => Stereo
        _ => Mono
      },
    )
  }
  let source = if gen.next(2) == 0 {
    @graph.DspNode::oscillator(Saw, 220.0)
  } else {
    @graph.DspNode::constant(0.5)
  }
  let entries = [("osc", source)]
  let mut first : (String, @graph.Channels, @graph.Channels)? = None
  for index, op in ops {
    let name = channels_name(index)
    let input = channels_name(index - 1)
    let got : @graph.Channels = if index == 0 {
      Mono
    } else {
      channels[index - 1]
    }
    let (node, need, second) : (
      @graph.DspNode,
      @graph.Channels?,
      @graph.Channels,
    ) = match op {
      Keep => (channels_stage(gen, input), None, Mono)
      Pan => (@graph.DspNode::pan(input, 0.0), Some(Mono), Mono)
      MixDown => (@graph.DspNode::stereo_mixdown(input), Some(Stereo), Mono)
      EnvelopeGain =>
        (
          @graph.DspNode::envelope_gain(input~, envelope="osc", amount=0.5),
          Some(Mono),
          Mono,
        )
      Mul => (@graph.DspNode::mul(input, "osc"), Some(Mono), Mono)
      Mix(None) => (@graph.DspNode::mix(input, "osc"), Some(Mono), Mono)
      Mix(Some(source)) =>
        (
          @graph.DspNode::mix(input, channels_name(source)),
          Some(Mono),
          channels[source],
        )
    }
    if first is None {
      if need is Some(need) && need != got {
        first = Some((name, need, got))
      } else if second is Stereo {
        first = Some((name, Mono, Stereo))
      }
    }
    entries.push((name, node))
  }
  entries.push(("out", @graph.DspNode::output(channels_name(count - 1))))
  let template = @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of(entries),
  )
  let bound = unbound(template)
  let ctx = channels_context()
  let last : @graph.Channels = if count == 0 {
    Mono
  } else {
    channels[count - 1]
  }
  fn expected(
    wanted : @graph.Channels?,
  ) -> (String, @graph.Channels, @graph.Channels)? {
    match (first, wanted) {
      (Some(error), _) => Some(error)
      (None, Some(wanted)) if last != wanted => Some(("out", wanted, last))
      (None, _) => None
    }
  }
  let compiled = (channels : @graph.Channels?) => {
    try @graph.Dsp::compile(bound, ctx, channels?) catch {
      error => Err(error)
    } noraise {
      dsp => Ok(dsp.channels())
    }
  }
  fn matches(
    result : Result[@graph.Channels, @graph.GraphCompileError],
    error : (String, @graph.Channels, @graph.Channels)?,
  ) -> Bool {
    match (result, error) {
      (Ok(got), None) => got == last
      (Err(WrongChannels(node, need, got)), Some((name, wanted, actual))) =>
        node == name && need == wanted && got == actual
      _ => false
    }
  }
  let requirements : Array[@graph.Channels?] = [Some(Mono), Some(Stereo), None]
  requirements.all(wanted => matches(compiled(wanted), expected(wanted)))
}

///|
test "prop: compile infers each signal's channel count and names the first node that gets the wrong one" {
  @qc.quick_check_fn(
    seed => channel_inference_holds(seed) catch { _ => false },
    max_success=1000,
  )
}

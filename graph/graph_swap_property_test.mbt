///|
/// Whether `got` is `old` crossfaded equal-power over `fade` samples into
/// `new`, each block holding `size` samples of each channel, left before
/// right, and 0 where that blend is not finite.
fn crossfaded(
  got : Array[Double],
  old : Array[Double],
  new : Array[Double],
  fade : Int32,
  size : Int32,
  channels : Int32,
) -> Bool {
  guard got.length() == new.length() && old.length() == new.length() else {
    return false
  }
  let width = size * channels
  let fading = (fade + size - 1) / size * width
  for k, sample in got {
    if k >= fading {
      guard sample == new[k] else { return false }
      continue
    }
    let at = k / width * size + k % size
    let progress = if at >= fade {
      1.0
    } else {
      at.to_double() / fade.to_double()
    }
    let angle = progress * 0.5 * @math.PI
    let old_gain = Float::from_double(@math.cos(angle))
    let new_gain = Float::from_double(@math.sin(angle))
    let want = Float::from_double(old[k]) * old_gain +
      Float::from_double(new[k]) * new_gain
    guard sample == (if want.is_finite() { want.to_double() } else { 0.0 }) else {
      return false
    }
  }
  true
}

///|
/// A hot swap from `old`, compiled at `ctx` to a stereo output when
/// `stereo`, else a mono one, with `new`, compiled at `next_ctx`, queued;
/// and what queueing returned.
fn swap_rig(
  old : @graph.GraphDocument,
  new : @graph.GraphDocument,
  stereo : Bool,
  fade : Int32,
  ctx : DspContext,
  next_ctx : DspContext,
) -> (GraphRig, Result[Unit, @graph.HotSwapQueueError]) raise {
  let channels = rig_channels(stereo)
  let swap = @graph.LivePatch::from_audio(
    @graph.AudioPatch::compile(controlled(old), ctx, channels~),
    crossfade_samples=fade,
  )
  let next = @graph.AudioPatch::compile(controlled(new), next_ctx, channels~)
  let queued = Ok(swap.swap(next)) catch { error => Err(error) }
  (
    {
      block: rig_block(
        ctx,
        swap.channels(),
        () => swap.process(ctx),
        swap.left(),
        swap.right(),
      ),
      set: (key, value) => swap.set(key, value),
      set_all: writes => swap.apply(staged(key => swap.slot(key), writes)),
      last_rejection: () => swap.last_rejection(),
    },
    queued,
  )
}

///|
/// Every parameter key `ctl_bindings(document)` binds.
fn param_keys(document : @graph.GraphDocument) -> Array[Ctl] {
  let graph = @graph.AnalyzedGraph::analyze(document)
  let keys = []
  for entry in document.entries() {
    for param in every_graph_param {
      if resolved_param(graph, entry.0, param) is Some(_) {
        keys.push(Ctl::Param(entry.0, param))
      }
    }
  }
  keys
}

///|
/// A value for `param`, sometimes outside its domain or a generated graph's.
fn swap_value(gen : ChannelsGen, param : @graph.GraphParam) -> Double {
  guard gen.next(4) != 0 else { return 0.0 / 0.0 }
  match param {
    Frequency => gen.between(50.0, 2000.0)
    Cutoff => gen.between(200.0, 6000.0)
    Q | Threshold => gen.between(0.2, 2.0)
    Feedback => gen.between(0.0, 0.9)
    DelayTime => gen.between(0.0, 0.0015)
    _ => gen.between(-1.0, 1.0)
  }
}

///|
fn swap_matches_model(seed : Int32, stereo : Bool) -> Bool raise {
  let gen = ChannelsGen(seed)
  let generate = if stereo { gen_stereo_graph } else { gen_mono_graph }
  let old = generate(gen.next(1 << 30))
  let new = generate(gen.next(1 << 30))
  let fade = if gen.next(4) == 0 { 0 } else { gen.next(301) }
  let ctx = channels_context()
  let (swap, queued) = swap_rig(old, new, stereo, fade, ctx, ctx)
  guard queued is Ok(_) else { return false }
  let keys = param_keys(old)
  for key in param_keys(new) {
    if !keys.contains(key) {
      keys.push(key)
    }
  }
  keys.push(Ctl::Param("ghost", Amount))
  let key = keys[gen.next(keys.length())]
  let param = match key {
    Param(_, param) => param
    Gate(_) => Amount
  }
  let value = swap_value(gen, param)
  let active = graph_rig(old, stereo, ctx)
  let pending = graph_rig(new, stereo, ctx)
  let refusal = match (active.set)(key, value) {
    Applied =>
      match (pending.set)(key, value) {
        Applied => None
        error => Some((error, (pending.last_rejection)()))
      }
    error => Some((error, (active.last_rejection)()))
  }
  let old_ref = graph_rig(old, stereo, ctx)
  let new_ref = graph_rig(new, stereo, ctx)
  match ((swap.set)(key, value), refusal) {
    (Applied, None) => {
      ignore((old_ref.set)(key, value))
      ignore((new_ref.set)(key, value))
    }
    (error, Some((wanted, rejection))) if !(error is Applied) => {
      guard error == wanted && same((swap.last_rejection)(), rejection) else {
        return false
      }
    }
    _ => return false
  }
  let blocks = (fade + 63) / 64 + 2
  crossfaded(
    blocks_of(swap.block, blocks),
    blocks_of(old_ref.block, blocks),
    blocks_of(new_ref.block, blocks),
    fade,
    64,
    if stereo {
      2
    } else {
      1
    },
  )
}

///|
test "prop: a hot swap crossfades equal-power into the queued graph, which takes the writes both graphs take" {
  @qc.quick_check_fn(
    seed => {
      (swap_matches_model(seed, false) && swap_matches_model(seed, true)) catch {
        _ => false
      }
    },
    max_success=200,
  )
}

///|
/// Constant graphs at levels up to the largest finite Float, panned when stereo:
/// the hot swap plays the same crossfade, 0 where the blend overflows.
fn swap_replaces_overflow(seed : Int32, stereo : Bool) -> Bool raise {
  let gen = ChannelsGen(seed)
  let levels = [0.5, -0.5, 2.5e38, -2.5e38, 3.4028234663852886e38]
  let level_graph = () => {
    let level = @graph.DspNode::constant(levels[gen.next(levels.length())])
    if stereo {
      @graph.GraphDocument::of([
        ("level", level),
        ("pan", @graph.DspNode::pan("level", gen.between(-1.0, 1.0))),
        ("out", @graph.DspNode::output("pan")),
      ])
    } else {
      @graph.GraphDocument::of([
        ("level", level),
        ("out", @graph.DspNode::output("level")),
      ])
    }
  }
  let old = level_graph()
  let new = level_graph()
  let fade = 1 + gen.next(300)
  let ctx = channels_context()
  let (swap, queued) = swap_rig(old, new, stereo, fade, ctx, ctx)
  guard queued is Ok(_) else { return false }
  let blocks = (fade + 63) / 64 + 1
  crossfaded(
    blocks_of(swap.block, blocks),
    blocks_of(graph_rig(old, stereo, ctx).block, blocks),
    blocks_of(graph_rig(new, stereo, ctx).block, blocks),
    fade,
    64,
    if stereo {
      2
    } else {
      1
    },
  )
}

///|
test "prop: a hot swap plays 0 where its crossfade overflows" {
  @qc.quick_check_fn(
    seed => {
      (swap_replaces_overflow(seed, false) && swap_replaces_overflow(seed, true)) catch {
        _ => false
      }
    },
    max_success=200,
  )
}

///|
/// A hot swap refuses a replacement with the other channel count, naming
/// both counts, and plays on as if nothing had been queued.
fn refused_channel_swap_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let stereo = gen.next(2) == 0
  let generate = (stereo : Bool) => {
    if stereo {
      gen_stereo_graph(gen.next(1 << 30))
    } else {
      gen_mono_graph(gen.next(1 << 30))
    }
  }
  let old = generate(stereo)
  let other = generate(!stereo)
  let ctx = channels_context()
  let swap = @graph.LivePatch::from_audio(
    @graph.AudioPatch::compile(controlled(old), ctx),
    crossfade_samples=gen.next(301),
  )
  let played = rig_block(
    ctx,
    swap.channels(),
    () => swap.process(ctx),
    swap.left(),
    swap.right(),
  )
  let reference = graph_rig(old, stereo, ctx)
  let before = gen.next(4)
  guard blocks_of(played, before) == blocks_of(reference.block, before) else {
    return false
  }
  let other_graph = @graph.AudioPatch::compile(controlled(other), ctx)
  let queued = Ok(swap.swap(other_graph)) catch { error => Err(error) }
  guard queued is Err(ChannelMismatch(active, next)) &&
    active == rig_channels(stereo) &&
    next == rig_channels(!stereo) &&
    swap.channels() == rig_channels(stereo) else {
    return false
  }
  let keys = param_keys(old)
  keys.push_iter(param_keys(other).iter())
  keys.push(Ctl::Param("ghost", Amount))
  let key = keys[gen.next(keys.length())]
  let value = swap_value(
    gen,
    match key {
      Param(_, param) => param
      Gate(_) => Amount
    },
  )
  guard swap.set(key, value) == (reference.set)(key, value) else {
    return false
  }
  blocks_of(played, 3) == blocks_of(reference.block, 3)
}

///|
test "prop: a hot swap refuses a graph with another channel count and plays on unchanged" {
  @qc.quick_check_fn(
    seed => refused_channel_swap_holds(seed) catch { _ => false },
    max_success=200,
  )
}

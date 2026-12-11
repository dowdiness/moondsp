///|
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
fn swap_rig(
  old : @graph.Patch[Ctl],
  new : @graph.Patch[Ctl],
  stereo : Bool,
  fade : Int32,
  ctx : DspContext,
) -> (GraphRig, Result[Unit, @graph.LivePatchSwapError]) raise {
  let channels = rig_channels(stereo)
  let swap = @graph.LivePatch(old, ctx, crossfade_samples=fade, channels~)
  let queued = Ok(swap.swap(new)) catch { error => Err(error) }
  (
    {
      block: rig_block(
        ctx,
        swap.channels(),
        () => swap.process(),
        swap.left(),
        swap.right(),
      ),
      set: (key, value) => swap.set(key, value),
      set_all: writes => {
        swap.apply(
          staged(
            key => swap.control(key),
            key => swap.gate_control(key),
            writes,
          ),
        )
      },
      last_rejection: () => swap.last_rejection(),
    },
    queued,
  )
}

///|
fn patch_param_keys(patch : @graph.Patch[Ctl]) -> Array[Ctl] {
  let keys = []
  for entry in patch.bindings().in_order() {
    if entry.1 is Param(_, ..) && !keys.contains(entry.0) {
      keys.push(entry.0)
    }
  }
  keys
}

///|
fn swap_value(gen : ChannelsGen, param : @graph.NodeParam) -> Double {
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
  let (swap, queued) = swap_rig(old, new, stereo, fade, ctx)
  guard queued is Ok(_) else { return false }
  let keys = patch_param_keys(old)
  for key in patch_param_keys(new) {
    if !keys.contains(key) {
      keys.push(key)
    }
  }
  keys.push(Ctl::Param("ghost", Gain))
  let key = keys[gen.next(keys.length())]
  let param = match key {
    Param(_, param) => param
    Gate(_) => Gain
  }
  let value = swap_value(gen, param)
  let active = dsp_rig(
    @graph.AudioPatch(old, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  let pending = dsp_rig(
    @graph.AudioPatch(new, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  let refusal = match (active.set)(key, value) {
    Applied =>
      match (pending.set)(key, value) {
        Applied => None
        error => Some((error, (pending.last_rejection)()))
      }
    error => Some((error, (active.last_rejection)()))
  }
  let old_ref = dsp_rig(
    @graph.AudioPatch(old, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  let new_ref = dsp_rig(
    @graph.AudioPatch(new, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  match ((swap.set)(key, value), refusal) {
    (Applied, None) => {
      ignore((old_ref.set)(key, value))
      ignore((new_ref.set)(key, value))
    }
    (error, Some((wanted, rejection))) if !(error is Applied) => {
      guard error == wanted &&
        @debug.to_string((swap.last_rejection)()) == @debug.to_string(rejection) else {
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
fn swap_replaces_overflow(seed : Int32, stereo : Bool) -> Bool raise {
  let gen = ChannelsGen(seed)
  let levels = [0.5, -0.5, 2.5e38, -2.5e38, 3.4028234663852886e38]
  let level_graph = () => {
    let level = levels[gen.next(levels.length())]
    if stereo {
      let pan_pos = gen.between(-1.0, 1.0)
      @graph.Patch::build_stereo(p => p.constant(level).pan(pan_pos))
    } else {
      @graph.Patch::build(p => p.constant(level))
    }
  }
  let old : @graph.Patch[Ctl] = level_graph()
  let new : @graph.Patch[Ctl] = level_graph()
  let fade = 1 + gen.next(300)
  let ctx = channels_context()
  let (swap, queued) = swap_rig(old, new, stereo, fade, ctx)
  guard queued is Ok(_) else { return false }
  let blocks = (fade + 63) / 64 + 1
  let old_ref = dsp_rig(
    @graph.AudioPatch(old, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  let new_ref = dsp_rig(
    @graph.AudioPatch(new, ctx, channels=rig_channels(stereo)),
    ctx,
  )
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
  let swap = @graph.LivePatch(old, ctx, crossfade_samples=gen.next(301))
  let played = rig_block(
    ctx,
    swap.channels(),
    () => swap.process(),
    swap.left(),
    swap.right(),
  )
  let reference = dsp_rig(
    @graph.AudioPatch(old, ctx, channels=rig_channels(stereo)),
    ctx,
  )
  let before = gen.next(4)
  guard blocks_of(played, before) == blocks_of(reference.block, before) else {
    return false
  }
  let queued = Ok(swap.swap(other)) catch { error => Err(error) }
  guard queued is Err(RecompileRejected(WrongChannels(_, active, next))) &&
    active == rig_channels(stereo) &&
    next == rig_channels(!stereo) &&
    swap.channels() == rig_channels(stereo) else {
    return false
  }
  let keys = patch_param_keys(old)
  keys.push_iter(patch_param_keys(other).iter())
  keys.push(Ctl::Param("ghost", Gain))
  let key = keys[gen.next(keys.length())]
  let value = swap_value(
    gen,
    match key {
      Param(_, param) => param
      Gate(_) => Gain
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

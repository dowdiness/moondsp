///|
/// Dry mix, sends and ducking are independent of how onsets are produced.
priv struct Mixer {
  pools : Array[@moondsp.VoicePool[@control.Control]]
  scratch_output : @moondsp.StereoBuffer
  scratch_reverb_send : @moondsp.StereoBuffer
  scratch_delay_send : @moondsp.StereoBuffer
  scratch_duck : @moondsp.AudioBuffer
  duck_envelope : @moondsp.DuckEnvelope
  duck_trigger_pool : Int32?
  mut last_sanitized_count : Int32
  /// Where the slice being rendered starts in the host's block.
  mut offset : Int32
}

///|
fn Mixer::Mixer(
  ctx : @moondsp.DspContext,
  pools : Array[@moondsp.VoicePool[@control.Control]],
  duck_trigger_pool : Int32?,
) -> Mixer raise SetupError {
  if duck_trigger_pool is Some(index) && (index < 0 || index >= pools.length()) {
    raise InvalidDuckTrigger
  }
  {
    pools,
    scratch_output: ctx.make_stereo_buffer(),
    scratch_reverb_send: ctx.make_stereo_buffer(),
    scratch_delay_send: ctx.make_stereo_buffer(),
    scratch_duck: ctx.make_buffer(),
    duck_envelope: @moondsp.DuckEnvelope::default(ctx.sample_rate()),
    duck_trigger_pool,
    last_sanitized_count: 0,
    offset: 0,
  }
}

///|
fn Mixer::is_trigger(self : Mixer, pool : Int32) -> Bool {
  self.duck_trigger_pool is Some(index) && pool == index
}

///|
fn Mixer::has_followers(self : Mixer) -> Bool {
  self.pools.any(pool => pool.has_followers())
}

///|
fn pool_supports_hold(pool : @moondsp.VoicePool[@control.Control]) -> Bool {
  pool.bindings(Attack) is Some(_) &&
  pool.bindings(Decay) is Some(_) &&
  pool.bindings(Sustain) is Some(_) &&
  pool.bindings(Release) is Some(_)
}

///|
fn samples_per_cycle(bpm : Double, sample_rate_hz : Double) -> Double {
  240.0 / bpm * sample_rate_hz
}

///|
let empty_duck_array : FixedArray[Float] = []

///|
fn accumulate_stereo_slice(
  dest : @moondsp.MutStereoView,
  offset : Int32,
  src : @moondsp.StereoBuffer,
  count : Int32,
) -> Unit {
  let dl = dest.left()
  let dr = dest.right()
  let sl = src.left()
  let sr = src.right()
  for i in 0..<count {
    dl[offset + i] += sl.get(i)
    dr[offset + i] += sr.get(i)
  }
}

///|
fn sanitize_stereo(buf : @moondsp.MutStereoView, count : Int32) -> Int32 {
  let clamped = count.max(0).min(buf.length())
  @moondsp.sanitize_buffer(buf.left().mut_view(end=clamped)) +
  @moondsp.sanitize_buffer(buf.right().mut_view(end=clamped))
}

///|
/// Render the voice pools that may sound for `count` samples and accumulate into `output`
/// (starting at `offset`) and any active send buses.
fn Mixer::render_pools_slice(
  self : Mixer,
  offset : Int32,
  count : Int32,
  output : @moondsp.MutStereoView,
  reverb_send : @moondsp.MutStereoView,
  delay_send : @moondsp.MutStereoView,
) -> Unit {
  self.offset = offset
  let has_reverb = reverb_send.length() > 0
  let has_delay = delay_send.length() > 0
  let scratch_out = self.scratch_output.mut_view(end=count)
  let scratch_reverb = if has_reverb {
    self.scratch_reverb_send.mut_view(end=count)
  } else {
    @moondsp.MutStereoView::empty()
  }
  let scratch_delay = if has_delay {
    self.scratch_delay_send.mut_view(end=count)
  } else {
    @moondsp.MutStereoView::empty()
  }
  let active_duck_envelope = if self.duck_envelope.is_active() {
    self.duck_envelope.fill(self.scratch_duck.mut_view(end=count))
    self.scratch_duck.view(end=count)
  } else {
    empty_duck_array[:]
  }
  // WHY per-instrument scratch: each pool sanitizes its own output, so one
  // instrument's non-finite sample cannot erase another's contribution.
  for pool_index, pool in self.pools {
    guard pool.may_sound() else { continue }
    scratch_out.fill(0.0)
    if has_reverb {
      scratch_reverb.fill(0.0)
    }
    if has_delay {
      scratch_delay.fill(0.0)
    }
    // The trigger pool itself never self-ducks, so applying .duck(...) to a
    // stack containing the kick leaves the kick full-scale.
    let pool_duck_envelope = if self.is_trigger(pool_index) {
      empty_duck_array[:]
    } else {
      active_duck_envelope
    }
    pool.process(
      output=scratch_out,
      reverb_send=scratch_reverb,
      delay_send=scratch_delay,
      duck_envelope=pool_duck_envelope,
    )
    self.last_sanitized_count += pool.last_sanitized_count()
    accumulate_stereo_slice(output, offset, self.scratch_output, count)
    if has_reverb {
      accumulate_stereo_slice(
        reverb_send,
        offset,
        self.scratch_reverb_send,
        count,
      )
    }
    if has_delay {
      accumulate_stereo_slice(
        delay_send,
        offset,
        self.scratch_delay_send,
        count,
      )
    }
  }
}

///|
fn Mixer::clear(
  self : Mixer,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
) -> Unit {
  self.last_sanitized_count = 0
  output.fill(0.0)
  reverb.fill(0.0)
  delay.fill(0.0)
}

///|
fn Mixer::finish(
  self : Mixer,
  frames : Int32,
  output : @moondsp.MutStereoView,
  reverb : @moondsp.MutStereoView,
  delay : @moondsp.MutStereoView,
) -> Unit {
  self.last_sanitized_count += sanitize_stereo(output, frames) +
    sanitize_stereo(reverb, frames) +
    sanitize_stereo(delay, frames)
}

///|
fn Mixer::silence(self : Mixer) -> Unit {
  for pool in self.pools {
    pool.silence_all()
  }
  self.duck_envelope.reset()
}

///|
fn physical_samples(seconds : Double, sample_rate : Double) -> Int64 {
  let exact = seconds * sample_rate
  let truncated = exact.to_int64()
  if truncated.to_double() < exact {
    truncated + 1L
  } else {
    truncated
  }
}

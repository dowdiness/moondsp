///|
/// What voices play into when it is not the mix: the input of an effect that they share,
/// and what they send to a room and a delay before it.
pub struct EffectFeed {
  dry : FeedBus
  reverb : FeedBus
  delay : FeedBus
}

///|
#internal(scheduler)
pub fn EffectFeed::EffectFeed(context : DspContext) -> EffectFeed {
  { dry: FeedBus(context), reverb: FeedBus(context), delay: FeedBus(context), }
}

///|
/// Whether anything was added since it was emptied, silence too.
pub fn EffectFeed::is_fed(self : EffectFeed) -> Bool {
  self.dry.is_fed || self.reverb.is_fed || self.delay.is_fed
}

///|
pub fn EffectFeed::empty(self : EffectFeed) -> Unit {
  self.dry.empty()
  self.reverb.empty()
  self.delay.empty()
}

///|
/// Samples that several add to. It is silent wherever nothing was added since it was
/// emptied.
struct FeedBus {
  buffer : @dsp.StereoBuffer
  /// All of `buffer`, to write and to read, made once because a view is a construction on
  /// Wasm-GC.
  bus : MutStereoView
  samples : @dsp.StereoView
  mut is_fed : Bool
}

///|
fn FeedBus::FeedBus(context : DspContext) -> FeedBus {
  let buffer = context.make_stereo_buffer()
  let end = context.block_size
  {
    buffer,
    bus: buffer.mut_view(end~),
    samples: buffer.view(end~),
    is_fed: false,
  }
}

///|
pub fn FeedBus::buffer(self : FeedBus) -> @dsp.StereoBuffer {
  self.buffer
}

///|
/// All of `buffer`, to read.
pub fn FeedBus::samples(self : FeedBus) -> @dsp.StereoView {
  self.samples
}

///|
/// Whether anything was added since it was emptied, silence too.
pub fn FeedBus::is_fed(self : FeedBus) -> Bool {
  self.is_fed
}

///|
/// Where to add samples. `sanitize` them before they are read.
pub fn FeedBus::feed(self : FeedBus) -> MutStereoView {
  self.is_fed = true
  self.bus
}

///|
/// Replace the samples before `count` that are not finite with 0, and count them.
pub fn FeedBus::sanitize(self : FeedBus, count : Int32) -> Int32 {
  if self.is_fed {
    sanitize_lane(self.buffer.left, count) +
    sanitize_lane(self.buffer.right, count)
  } else {
    0
  }
}

///|
/// A view of `count` samples would be one more construction on Wasm-GC.
fn sanitize_lane(lane : @dsp.AudioBuffer, count : Int32) -> Int32 {
  let mut sanitized = 0
  for i in 0..<count {
    if !lane.get(i).is_finite() {
      lane.set(i, 0.0)
      sanitized += 1
    }
  }
  sanitized
}

///|
pub fn FeedBus::empty(self : FeedBus) -> Unit {
  if self.is_fed {
    self.buffer.fill(0.0)
    self.is_fed = false
  }
}

///|
/// Let the voice of `handle` play into `feed`, until its slot starts another note. A voice
/// that was not sent anywhere plays into the mix.
#internal(scheduler)
pub fn[K] VoicePool::send_to(
  self : VoicePool[K],
  handle : VoiceHandle,
  feed : EffectFeed,
) -> Unit {
  if self.resolve_slot(handle) is Some(slot) {
    slot.plays_into = Some(feed)
  }
}

///|
/// Whether a voice that sounds plays into `feed`.
#internal(scheduler)
pub fn[K] VoicePool::plays_into(self : VoicePool[K], feed : EffectFeed) -> Bool {
  self.slots
  .iter()
  .any(slot => {
    !(slot.state is VoiceState::Idle) &&
    slot.plays_into is Some(input) &&
    physical_equal(input, feed)
  })
}

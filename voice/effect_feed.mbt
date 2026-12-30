///|
/// What voices play into when it is not the mix: the input of an effect that they
/// share. It is silent wherever nothing was added since it was emptied.
struct EffectFeed {
  buffer : @dsp.StereoBuffer
  /// All of `buffer`, made once because a view is a construction on Wasm-GC.
  bus : MutStereoView
  mut is_fed : Bool
}

///|
#internal(scheduler)
pub fn EffectFeed::EffectFeed(context : DspContext) -> EffectFeed {
  let buffer = context.make_stereo_buffer()
  { buffer, bus: buffer.mut_view(end=context.block_size), is_fed: false, }
}

///|
pub fn EffectFeed::left(self : EffectFeed) -> @dsp.AudioBuffer {
  self.buffer.left
}

///|
pub fn EffectFeed::right(self : EffectFeed) -> @dsp.AudioBuffer {
  self.buffer.right
}

///|
/// Whether anything was added since it was emptied, silence too.
pub fn EffectFeed::is_fed(self : EffectFeed) -> Bool {
  self.is_fed
}

///|
/// Where to add samples. `sanitize` them before they are read.
pub fn EffectFeed::feed(self : EffectFeed) -> MutStereoView {
  self.is_fed = true
  self.bus
}

///|
/// Replace the samples before `count` that are not finite with 0, and count them.
pub fn EffectFeed::sanitize(self : EffectFeed, count : Int32) -> Int32 {
  sanitize_lane(self.left(), count) + sanitize_lane(self.right(), count)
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
pub fn EffectFeed::empty(self : EffectFeed) -> Unit {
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

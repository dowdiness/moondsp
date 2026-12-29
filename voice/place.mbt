///|
/// What voices play into when it is not the mix: the input of an effect that they
/// share. It is silent wherever nothing was added since it was emptied.
struct PlaceInput {
  buffer : @dsp.StereoBuffer
  /// All of `buffer`, made once because a view is a construction on Wasm-GC.
  bus : MutStereoView
  mut is_fed : Bool
}

///|
#internal(scheduler)
pub fn PlaceInput::PlaceInput(context : DspContext) -> PlaceInput {
  let buffer = context.make_stereo_buffer()
  { buffer, bus: buffer.mut_view(end=context.block_size), is_fed: false, }
}

///|
pub fn PlaceInput::left(self : PlaceInput) -> @dsp.AudioBuffer {
  self.buffer.left
}

///|
pub fn PlaceInput::right(self : PlaceInput) -> @dsp.AudioBuffer {
  self.buffer.right
}

///|
/// Whether anything was added since it was emptied, silence too.
pub fn PlaceInput::is_fed(self : PlaceInput) -> Bool {
  self.is_fed
}

///|
/// Where to add samples. `sanitize` them before they are read.
pub fn PlaceInput::feed(self : PlaceInput) -> MutStereoView {
  self.is_fed = true
  self.bus
}

///|
/// Replace the samples before `count` that are not finite with 0, and count them.
pub fn PlaceInput::sanitize(self : PlaceInput, count : Int32) -> Int32 {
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
pub fn PlaceInput::empty(self : PlaceInput) -> Unit {
  if self.is_fed {
    self.buffer.fill(0.0)
    self.is_fed = false
  }
}

///|
/// Let the voice of `handle` play into `into`, until its slot starts another note. A voice
/// that was not sent anywhere plays into the mix.
#internal(scheduler)
pub fn[K] VoicePool::send_to(
  self : VoicePool[K],
  handle : VoiceHandle,
  into : PlaceInput,
) -> Unit {
  if self.resolve_slot(handle) is Some(slot) {
    slot.into = Some(into)
  }
}

///|
/// Whether a voice that sounds plays into `into`.
#internal(scheduler)
pub fn[K] VoicePool::plays_into(self : VoicePool[K], into : PlaceInput) -> Bool {
  self.slots
  .iter()
  .any(slot => {
    !(slot.state is VoiceState::Idle) &&
    slot.into is Some(input) &&
    physical_equal(input, into)
  })
}

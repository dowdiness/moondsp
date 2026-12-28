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
  { buffer, bus: buffer.mut_view(end=context.block_size()), is_fed: false, }
}

///|
pub fn PlaceInput::left(self : PlaceInput) -> @dsp.AudioBuffer {
  self.buffer.left()
}

///|
pub fn PlaceInput::right(self : PlaceInput) -> @dsp.AudioBuffer {
  self.buffer.right()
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
  @dsp.sanitize_buffer(self.bus.left().mut_view(end=count)) +
  @dsp.sanitize_buffer(self.bus.right().mut_view(end=count))
}

///|
pub fn PlaceInput::empty(self : PlaceInput) -> Unit {
  if self.is_fed {
    self.buffer.fill(0.0)
    self.is_fed = false
  }
}

///|
let no_places : FixedArray[PlaceInput] = []

///|
/// Let the voice of `handle` play into the place at `into` among those that `process` is
/// given, until its slot starts another note. A voice that was not sent anywhere plays
/// into the mix.
#internal(scheduler)
pub fn[K] VoicePool::send_to(
  self : VoicePool[K],
  handle : VoiceHandle,
  into : Int32,
) -> Unit {
  if self.resolve_slot(handle) is Some(slot) {
    slot.into = into
  }
}

///|
/// Whether all voices ring in one body.
#internal(scheduler)
pub fn[K] VoicePool::has_body(self : VoicePool[K]) -> Bool {
  self.body is Some(_)
}

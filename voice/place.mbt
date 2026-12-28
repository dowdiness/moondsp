///|
/// What voices play into when it is not the mix: the input of an effect that they
/// share. It is silent wherever nothing was added since it was emptied.
pub struct PlaceInput {
  priv buffer : @dsp.StereoBuffer
  /// All of `buffer`, made once because a view is a construction on Wasm-GC.
  priv bus : MutStereoView
  priv mut is_fed : Bool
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
/// Where to add finite samples.
pub fn PlaceInput::feed(self : PlaceInput) -> MutStereoView {
  self.is_fed = true
  self.bus
}

///|
pub fn PlaceInput::empty(self : PlaceInput) -> Unit {
  if self.is_fed {
    self.buffer.fill(0.0)
    self.is_fed = false
  }
}

///|
/// Add what a voice gives, and count its samples that are not finite, which are left
/// out. The steps are those of `mix_voice_into_bus`.
fn PlaceInput::add_voice(
  self : PlaceInput,
  input : @dsp.StereoView,
  count : Int32,
  left_gain : Float,
  right_gain : Float,
  duck_envelope : ArrayView[Float],
  duck_depth : Float,
) -> Int32 {
  let bus = self.feed()
  let out_l = bus.left()
  let out_r = bus.right()
  let left = input.left()
  let right = input.right()
  let is_ducked = duck_envelope.length() > 0 && duck_depth > 0.0
  let mut lost = 0
  for i in 0..<count {
    let duck : Float = if is_ducked {
      sample_duck_gain(duck_envelope, i, duck_depth)
    } else {
      1.0
    }
    let l = left[i] * duck * left_gain
    let r = right[i] * duck * right_gain
    if l.is_finite() {
      out_l[i] += l
    } else {
      lost += 1
    }
    if r.is_finite() {
      out_r[i] += r
    } else {
      lost += 1
    }
  }
  lost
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

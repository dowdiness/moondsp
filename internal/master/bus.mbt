///|
/// The stereo mix and its two sends. Each performance owns one bus and
/// reuses all of its buffers across blocks.
pub struct Bus {
  priv reverb : @moondsp.StereoReverb
  delay : @moondsp.StereoDelay
  dynamics : @moondsp.MasterDynamics
  reverb_send : @moondsp.StereoBuffer
  reverb_wet : @moondsp.StereoBuffer
  delay_send : @moondsp.StereoBuffer
  delay_wet : @moondsp.StereoBuffer
  output : @moondsp.StereoBuffer
  output_view : @moondsp.StereoView
}

///|
pub fn Bus::Bus(ctx : @moondsp.DspContext, bpm : @moondsp.Bpm) -> Bus {
  let size = ctx.block_size
  let output = ctx.make_stereo_buffer()
  let output_view = output.view(end=size)
  {
    reverb: @moondsp.StereoReverb::StereoReverb(ctx.sample_rate) catch {
      _ => abort("the default reverb, decay 2.4 s and damping 0.35, is valid")
    },
    delay: @moondsp.StereoDelay::StereoDelay(ctx.sample_rate, bpm~) catch {
      _ => abort("the default stereo delay is valid")
    },
    dynamics: @moondsp.MasterDynamics(ctx.sample_rate),
    reverb_send: ctx.make_stereo_buffer(),
    reverb_wet: ctx.make_stereo_buffer(),
    delay_send: ctx.make_stereo_buffer(),
    delay_wet: ctx.make_stereo_buffer(),
    output,
    output_view,
  }
}

///|
pub fn Bus::reset(self : Bus) -> Unit {
  self.reverb.reset()
  self.delay.reset()
  self.dynamics.reset()
}

///|
/// The seconds until what is in the room and the delay has fallen by 75 dB, if `room` and
/// `delay` say what is sent to.
pub fn Bus::sends_tail(self : Bus, room~ : Bool, delay~ : Bool) -> Double {
  let room = if room { self.reverb.tail() } else { 0.0 }
  let delay = if delay { self.delay.tail() } else { 0.0 }
  room.max(delay)
}

///|
/// The same with what comes after them.
pub fn Bus::tail(self : Bus, room~ : Bool, delay~ : Bool) -> Double {
  self.sends_tail(room~, delay~) + self.dynamics.tail()
}

///|
/// Mix the sends into this block and return the number of repaired samples.
pub fn Bus::finish(
  self : Bus,
  gain : Float,
  frames~ : Int32 = self.output.length(),
) -> Int32 {
  let size = frames
  let left = self.output.left
  let right = self.output.right
  self.reverb.process(
    input=self.reverb_send.view(end=size),
    output=self.reverb_wet.mut_view(end=size),
  )
  self.delay.process(
    input=self.delay_send.view(end=size),
    output=self.delay_wet.mut_view(end=size),
  )
  let reverb_left = self.reverb_wet.left
  let reverb_right = self.reverb_wet.right
  let delay_left = self.delay_wet.left
  let delay_right = self.delay_wet.right
  for i in 0..<size {
    left.set(i, (left.get(i) + reverb_left.get(i) + delay_left.get(i)) * gain)
    right.set(
      i,
      (right.get(i) + reverb_right.get(i) + delay_right.get(i)) * gain,
    )
  }
  let pre_sanitized = @moondsp.sanitize_buffer(left.mut_view(end=size)) +
    @moondsp.sanitize_buffer(right.mut_view(end=size))
  self.dynamics.process_in_place(self.output.mut_view(end=size))
  pre_sanitized +
  @moondsp.sanitize_buffer(left.mut_view(end=size)) +
  @moondsp.sanitize_buffer(right.mut_view(end=size))
}

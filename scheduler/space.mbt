///|
/// A room or a delay before an effect. What is sent to it goes into the effect as well.
priv struct Space {
  device : SpaceDevice
  /// What comes out, made once because a view is a construction on Wasm-GC.
  wet : @moondsp.MutStereoView
  /// Otherwise it is silent, inside too, until something is sent to it.
  mut is_awake : Bool
  /// For how many samples nothing could be heard of what goes in and what comes out.
  mut quiet : Int32
}

///|
priv enum SpaceDevice {
  Room(@moondsp.StereoReverb)
  Delay(@moondsp.StereoDelay)
}

///|
/// Like the room that all share. Not on the audio thread: it allocates.
fn Space::room(ctx : @moondsp.DspContext) -> Space {
  let room = @moondsp.StereoReverb::StereoReverb(ctx.sample_rate) catch {
    error => abort("the usual room is valid: \{error}")
  }
  Space::of(ctx, Room(room))
}

///|
/// Like the delay that all share. Not on the audio thread: it allocates.
fn Space::delay(
  ctx : @moondsp.DspContext,
  config : @moondsp.StereoDelayConfig,
) -> Space {
  let delay = @moondsp.StereoDelay::StereoDelay(ctx.sample_rate, config~) catch {
    error => abort("a delay of the usual length is valid: \{error}")
  }
  Space::of(ctx, Delay(delay))
}

///|
fn Space::of(ctx : @moondsp.DspContext, device : SpaceDevice) -> Space {
  let wet = ctx.make_stereo_buffer().mut_view(end=ctx.block_size)
  { device, wet, is_awake: false, quiet: 0, }
}

///|
/// Take `count` samples of what was `sent`, and add what comes out to `output`. Counts what
/// was not finite.
fn Space::render(
  self : Space,
  sent : @moondsp.FeedBus,
  output : @moondsp.FeedBus,
  count : Int32,
) -> Int32 {
  if sent.is_fed() && !self.is_awake {
    self.is_awake = true
    self.quiet = 0
  }
  guard self.is_awake else { return 0 }
  let sanitized = sent.sanitize(count)
  let input = sent.samples()
  let in_l = input.left
  let in_r = input.right
  let { wet, .. } = self
  match self.device {
    Room(room) => room.process(input~, output=wet, frames=count)
    Delay(delay) => delay.process(input~, output=wet, frames=count)
  }
  let wet_l = wet.left
  let wet_r = wet.right
  let bus = output.feed()
  let out_l = bus.left
  let out_r = bus.right
  let mut quiet = self.quiet
  for i in 0..<count {
    let l = wet_l[i]
    let r = wet_r[i]
    out_l[i] += l
    out_r[i] += r
    if @moondsp.is_audible(l) ||
      @moondsp.is_audible(r) ||
      @moondsp.is_audible(in_l[i]) ||
      @moondsp.is_audible(in_r[i]) {
      quiet = 0
    } else {
      quiet += 1
    }
  }
  self.quiet = quiet
  sanitized
}

///|
/// Let it sleep if nothing of the past is on its way in it.
fn Space::update_sleep(self : Space) -> Unit {
  guard self.is_awake else { return }
  let longest = match self.device {
    Room(room) => room.longest_way()
    Delay(delay) => delay.longest_way()
  }
  if self.quiet > longest {
    self.reset()
  }
}

///|
fn Space::reset(self : Space) -> Unit {
  // One that sleeps has been reset.
  guard self.is_awake else { return }
  match self.device {
    Room(room) => room.reset()
    Delay(delay) => delay.reset()
  }
  self.is_awake = false
}

///|
/// The room and the delay before an effect, where notes or other effects send to them.
priv struct Spaces {
  mut room : Space?
  mut delay : Space?
}

///|
/// Those that `playable` hears and that are not in `made`. Not on the audio thread.
fn Spaces::missing(
  ctx : @moondsp.DspContext,
  playable : PlayableEffect,
  made~ : Spaces,
) -> Spaces {
  {
    room: if playable.hears_room && made.room is None {
      Some(Space::room(ctx))
    } else {
      None
    },
    delay: if made.delay is None {
      playable.delay.map(config => Space::delay(ctx, config))
    } else {
      None
    },
  }
}

///|
/// The seconds that these remember, of both ears.
fn spaces_past(room~ : Bool, delay~ : Bool) -> Double {
  (if room { @moondsp.StereoReverb::past() } else { 0.0 }) +
  (if delay { @moondsp.StereoDelay::past() } else { 0.0 })
}

///|
fn Spaces::none() -> Spaces {
  { room: None, delay: None, }
}

///|
/// Take those of `other` that are not here, and delay as `playable` says. What is not
/// heard any more stays, as it can ring out.
fn Spaces::take(
  self : Spaces,
  other : Spaces,
  playable : PlayableEffect,
) -> Unit {
  if other.room is Some(_) {
    self.room = other.room
  }
  if other.delay is Some(_) {
    self.delay = other.delay
  }
  if self.delay is Some({ device: Delay(delay), .. }) &&
    playable.delay is Some(config) {
    delay.configure(config)
  }
}

///|
fn Spaces::set_tempo(self : Spaces, bpm : @moondsp.Bpm) -> Unit {
  if self.delay is Some({ device: Delay(delay), .. }) {
    delay.set_bpm(bpm)
  }
}

///|
/// What was sent to them goes through them and is added to what plays into the effect.
/// Counts what was not finite.
fn Spaces::render(
  self : Spaces,
  input : @moondsp.EffectFeed,
  count : Int32,
) -> Int32 {
  let mut sanitized = 0
  if self.room is Some(room) {
    sanitized += room.render(input.reverb, input.dry, count)
  }
  if self.delay is Some(delay) {
    sanitized += delay.render(input.delay, input.dry, count)
  }
  sanitized
}

///|
fn Spaces::may_sound(self : Spaces) -> Bool {
  self.room is Some({ is_awake: true, .. }) ||
  self.delay is Some({ is_awake: true, .. })
}

///|
fn Spaces::update_sleep(self : Spaces) -> Unit {
  if self.room is Some(room) {
    room.update_sleep()
  }
  if self.delay is Some(delay) {
    delay.update_sleep()
  }
}

///|
fn Spaces::reset(self : Spaces) -> Unit {
  if self.room is Some(room) {
    room.reset()
  }
  if self.delay is Some(delay) {
    delay.reset()
  }
}

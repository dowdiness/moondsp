///|
#internal(realtime_transport)
pub struct ScoreChannel {
  priv player : Player
  priv stream : @scheduler.Stream
  priv selected : Session
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::ScoreChannel(
  key : @port.Key,
  player : Player,
  read : @port.Region,
) -> ScoreChannel {
  guard player.session is Empty else {
    abort("score channel requires a new player")
  }
  let stream = @scheduler.Stream(key, player.scheduler, read)
  { player, stream, selected: Selected(choice=Shared(stream), phase=Ready), }
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::pools(self : ScoreChannel) -> Int32 {
  self.stream.pools()
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::key_mask(self : ScoreChannel, i : Int32) -> UInt32 {
  self.stream.key_mask(i)
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::pool_voices(self : ScoreChannel, i : Int32) -> Int32 {
  self.stream.pool_voices(i)
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::base(self : ScoreChannel) -> Int32 {
  self.stream.base()
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::grant(self : ScoreChannel) -> Int32 {
  self.stream.grant()
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::stop(self : ScoreChannel) -> Unit {
  let p = self.player
  guard p.session is Selected(..) else { return }
  p.scheduler.reset_transport()
  p.cut_ticks = 0L
  p.bus.reset()
  p.session = Empty
}

///|
#internal(realtime_transport)
#derive(Eq, Debug)
pub(all) enum SwitchMode {
  Replace
  Restart
}

///|
#internal(realtime_transport)
pub fn ScoreChannel::decide(
  self : ScoreChannel,
  slot~ : Int32,
  mode~ : SwitchMode,
) -> @port.Publication {
  let restart = mode is Restart
  let p = self.player
  let phase = match p.session {
    Empty => Phase::Ready
    Selected(phase~, ..) => phase
    Fault(_) => return Faulted
  }
  let continuing = !restart && phase.continues_on_replace()
  let result = self.stream.select(slot, continuing)
  guard result is Accepted else { return result }
  if restart || continuing {
    p.install(self.stream, restart~)
  }
  guard self.selected is (Selected(..) as selected) else {
    abort("missing selection")
  }
  selected.phase = if restart { Playing } else { phase }
  p.session = self.selected
  Accepted
}

///|
fn Player::install(
  self : Player,
  stream : @scheduler.Stream,
  restart~ : Bool,
) -> Unit {
  stream.install(self.catalog(), restart~)
  if restart {
    self.cut_ticks = 0L
    self.bus.reset()
  }
  self.bus.delay.set_taps(
    @moondsp.Bpm::assume_valid(stream.tempo().bpm()),
    stream.setting(1),
    stream.setting(2),
    stream.setting(3),
    stream.setting(4),
  )
  self.bus.dynamics.set_glue(stream.setting(5), stream.setting(6))
}

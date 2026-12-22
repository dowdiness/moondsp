///|
#cfg(target="wasm-gc")
fn play_warmup_note(sounds : @player.Sounds) -> @player.Player {
  let ctx = try! @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let player = try! @player.Player(ctx, sounds)
  let channel = @player.ScoreChannel(@port.key, player, @port.warmup_region())
  guard channel.decide(slot=1, expired=false, restart=true) is Accepted else {
    abort("Cannot start warmup note")
  }
  guard player.process() is None else { abort("Cannot render warmup note") }
  player
}

///|
#cfg(target="wasm-gc")
#export_name("player_warm_up")
pub fn player_warm_up() -> Unit {
  ignore(play_warmup_note(@sounds.standard()))
}

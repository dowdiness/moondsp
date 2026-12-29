///|
test "binding fixes the scheduler, even between equal formats" {
  for other in [128, 129] {
    let a = test_player(block_size=128)
    let b = test_player(block_size=other)
    let prepared = @mini.PreparedScore::from_input(
      @mini.PlaybackInput::text("bpm(1000); note(\"60\")"),
    )
    let x = @local.compile(a.scheduler, prepared, sounds=a.sounds.specs()).0
    let y = @local.compile(b.scheduler, prepared, sounds=b.sounds.specs()).0
    let before = b.scheduler.bpm()
    let playback = x.at(@transport.Tempo(1000.0), places=@scheduler.no_places)
    @scheduler.start(playback)
    assert_eq(a.scheduler.bpm(), 1000.0)
    assert_eq(b.scheduler.bpm(), before)
    @scheduler.start(y.at(@transport.Tempo(900.0), places=@scheduler.no_places))
    assert_eq(b.scheduler.bpm(), 900.0)
    assert_eq(a.scheduler.bpm(), 1000.0)
  }
}

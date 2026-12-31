///|
test "binding fixes the scheduler, even between equal formats" {
  for other in [128, 129] {
    let a = test_player(block_size=128)
    let b = test_player(block_size=other)
    let prepared = @mini.compile("bpm(1000); note(\"60\")")
    let x = @local.compile(
        a.scheduler,
        prepared,
        sounds=sounds_pool_specs(a.sounds),
      ).0
    let y = @local.compile(
        b.scheduler,
        prepared,
        sounds=sounds_pool_specs(b.sounds),
      ).0
    let before = b.scheduler.bpm()
    let playback = x.at(@meter.Tempo(1000.0), effects=@scheduler.no_effects)
    playback.exchange().start(entries=[])
    assert_eq(a.scheduler.bpm(), 1000.0)
    assert_eq(b.scheduler.bpm(), before)
    y
    .at(@meter.Tempo(900.0), effects=@scheduler.no_effects)
    .exchange()
    .start(entries=[])
    assert_eq(b.scheduler.bpm(), 900.0)
    assert_eq(a.scheduler.bpm(), 1000.0)
  }
}

///|
test "panic a score whose sounds were not taken cannot be played again" {
  let p = test_player()
  p.compile(@mini.compile("note(\"60\")")).start()
  p.compile(@mini.compile("note(\"62\")")).selection.playback.restart()
}

///|
test "panic a score that plays cannot lose its sounds" {
  let p = test_player()
  p.compile(@mini.compile("note(\"60\")")).start()
  p.compile(@mini.compile("note(\"62\")")).selection.playback
  .exchange()
  .take(entries=[])
}

///|
test "panic what was prepared beside another score cannot be taken" {
  let p = test_player()
  let late = p.compile(@mini.compile("note(\"60\")")).selection.playback.exchange()
  p.compile(@mini.compile("note(\"62\")")).start()
  late.start(entries=[])
}

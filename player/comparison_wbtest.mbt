///|
test "the current repeating score owns both tempo entry points" {
  for paused in [false, true] {
    let p = test_player(block_size=128)
    let fast = @transport.Tempo(1000.0)
    let held = tracked(p, "bpm(1000);note(\"72\")")
    let short = tracked(
      p, "bpm(120);song(section(\"a\",1/256,note(\"60\")),part(\"p\",\"a\")).repeat()",
    )
    ignore(held.start())
    ignore(short.start())
    if paused {
      p.pause()
    }
    assert_true(
      raised(() => p.set_tempo(fast))
      is Some(@scheduler.FitError::RepeatShorterThanBlock),
    )
    assert_true(
      raised(() => p.scheduler.set_tempo(fast))
      is Some(@scheduler.FitError::RepeatShorterThanBlock),
    )
    assert_eq(p.bpm(), 120.0)
    assert_eq(p.scheduler.bpm(), 120.0)
    assert_eq(p.sample_position(), 0.0)
    let mut hits = 0
    p.observe_onsets(Some((_, _) => hits += 1))
    p.play()
    assert_eq(p.process(), None)
    assert_eq(hits, 1)
  }
}

///|
test "ending after live tempo edit preserves tail PCM and replays at effective tempo" {
  let a = test_player(block_size=128)
  let b = test_player(block_size=128)
  let src = "song(bpm(120),section(\"a\",1/100,note(\"60\").release(2)),part(\"p\",\"a\"))"
  for p in [a, b] {
    ignore(tracked(p, src).start())
    assert_eq(p.process(), None)
    p.set_tempo(@transport.Tempo(240.0))
    for _ in 0..<4 {
      assert_eq(p.process(), None)
    }
    assert_eq(p.state(), Ended)
    assert_eq(p.sample_position(), 544.0)
  }
  tracked(b, "bpm(150);note(\"72\")").replace()
  b.set_tempo(@transport.Tempo(300.0))
  let mut energy = 0.0
  for _ in 0..<24 {
    assert_eq(a.process(), None)
    assert_eq(b.process(), None)
    for i in 0..<128 {
      assert_eq(a.output().left()[i], b.output().left()[i])
      assert_eq(a.output().right()[i], b.output().right()[i])
      energy += a.output().left()[i].abs().to_double()
    }
  }
  assert_true(energy > 0.0)
  assert_eq(b.scheduler.bpm(), 240.0)
  a.play()
  b.play()
  assert_eq(a.scheduler.bpm(), 240.0)
  assert_eq(b.scheduler.bpm(), 300.0)
  assert_eq(a.sample_position(), 0.0)
  assert_eq(b.sample_position(), 0.0)
}

///|
test "old performance handle after restart" {
  let p = test_player(block_size=128)
  let old = tracked(p, "note(\"60\")").start()
  ignore(tracked(p, "bpm(191);note(\"72\")").start())
  assert_eq(old.process(), None)
  assert_eq(p.sample_position(), 128.0)
  assert_eq(p.bpm(), 191.0)
}

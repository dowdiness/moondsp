///|
fn render_pcm_blocks(player : Player, blocks : Int32) -> Array[Float] raise {
  let out : Array[Float] = []
  let size = player.block_size()
  for _ in 0..<blocks {
    assert_true(player.process() is None)
    for i in 0..<size {
      out.push(player.output().left()[i])
      out.push(player.output().right()[i])
    }
  }
  out
}

///|
fn compile_mini_score(player : Player, source : String) -> Cue raise {
  player.compile(@mini.PlaybackInput::text(source))
}

///|
test "Reused player scratch buffers leak no stale state across restart and replay" {
  let source =
    #|bpm(240); $: note("C2*8 E2 G2*3").s("bass").lpf(saw.range(200, 3200).slow(2))
    #|$: s("bd*4 sd hh*8")
  let fresh = test_player()
  ignore(compile_mini_score(fresh, source).start())
  let expected_pcm = render_pcm_blocks(fresh, 120)
  assert_true(expected_pcm.iter().any(s => s.abs() > 0.001))

  // Warm up a second player with a different modulated song + pause/play + live replace,
  // then restart with `source` and verify bit-for-bit identical PCM.
  let reused = test_player()
  let warmup_song =
    #|bpm(240); song(
    #|  section("a", 1, note("G3*4 B3*4").pan(sine)),
    #|  section("b", 1, s("bd*4 cp*4 hh*8")),
    #|  part("p1", "a"),
    #|  part("p2", "b")
    #|)
  ignore(compile_mini_score(reused, warmup_song).start())
  ignore(render_pcm_blocks(reused, 80))
  reused.pause()
  ignore(render_pcm_blocks(reused, 4))
  reused.play()
  while reused.state() is Playing {
    assert_true(reused.process() is None)
  }
  assert_eq(reused.state(), Ended)
  ignore(render_pcm_blocks(reused, 16))

  // Now start `source` on the reused player: must match `fresh` sample-for-sample.
  ignore(compile_mini_score(reused, source).start())
  let actual_pcm = render_pcm_blocks(reused, 120)
  assert_eq(actual_pcm.length(), expected_pcm.length())
  for i in 0..<expected_pcm.length() {
    assert_eq(actual_pcm[i], expected_pcm[i])
  }
}

///|
test "Live replace with control-bus modulation and voice stealing stays deterministic" {
  let v1 =
    #|bpm(240); $: note("C3*8 E3*8").lpf(saw.range(300, 2400))
    #|$: s("bd*4 hh*8")
  let v2 =
    #|bpm(240); $: note("G3*8 B3*8").lpf(tri.range(400, 3600)).pan(sine)
    #|$: s("bd*2 sd*2 hh*8")
  let a = test_player()
  let b = test_player()
  let mut onsets_a = 0
  let mut onsets_b = 0
  let mut signals_a = 0
  let mut signals_b = 0
  a.observe_onsets(Some((_, _) => onsets_a += 1))
  b.observe_onsets(Some((_, _) => onsets_b += 1))
  a.observe_signals(Some((_, _, _, _) => signals_a += 1))
  b.observe_signals(Some((_, _, _, _) => signals_b += 1))

  ignore(compile_mini_score(a, v1).start())
  ignore(compile_mini_score(b, v1).start())
  let pcm_a1 = render_pcm_blocks(a, 60)
  let pcm_b1 = render_pcm_blocks(b, 60)
  assert_eq(pcm_a1, pcm_b1)

  compile_mini_score(a, v2).replace()
  compile_mini_score(b, v2).replace()
  let pcm_a2 = render_pcm_blocks(a, 120)
  let pcm_b2 = render_pcm_blocks(b, 120)
  assert_eq(pcm_a2, pcm_b2)
  assert_eq(onsets_a, onsets_b)
  assert_eq(signals_a, signals_b)
  assert_true(pcm_a2.iter().any(s => s.abs() > 0.001))
}

///|
test "Multi-section song with nested combinators and control buses renders identically across reused player" {
  let song_source =
    #|bpm(240); song(
    #|  section("intro", 2, stack(
    #|    note("C3(3,8) E3(3,8,1)").gate(0.5).every(2, rev()).lpf(saw.range(300, 2800)),
    #|    s("bd(3,8) hh*4").degradeBy(0.2)
    #|  )),
    #|  section("drop", 2, stack(
    #|    note("C2*4 G2*4").slow(2).jux(rev()).pan(sine).gain(0.5),
    #|    s("bd*4 sd*2 hh*8").fast(2)
    #|  )),
    #|  part("p1", "intro"),
    #|  part("p2", "drop")
    #|)
  let fresh = test_player()
  let mut fresh_onsets = 0
  fresh.observe_onsets(Some((_, _) => fresh_onsets += 1))
  ignore(compile_mini_score(fresh, song_source).start())
  let expected_pcm = render_pcm_blocks(fresh, 240)
  assert_true(fresh_onsets > 0)
  assert_true(expected_pcm.iter().any(s => s.abs() > 0.001))

  // Render the same multi-section song twice on one reused player after an unrelated warmup.
  let reused = test_player()
  ignore(
    compile_mini_score(
      reused, "bpm(240); $: note(\"A4*8\").lpf(tri.range(500, 2000))",
    ).start(),
  )
  ignore(render_pcm_blocks(reused, 40))

  let mut reused_onsets = 0
  reused.observe_onsets(Some((_, _) => reused_onsets += 1))
  ignore(compile_mini_score(reused, song_source).start())
  let actual_pcm = render_pcm_blocks(reused, 240)
  assert_eq(reused_onsets, fresh_onsets)
  assert_eq(actual_pcm, expected_pcm)
}

///|
test "Ended song with long release still observes time-transformed control signals" {
  let source = "song(bpm(240),section(\"a\",1/4,note(\"60\").lpf(saw.range(200,4000).slow(4)).pan(tri).release(10)),part(\"a1\",\"a\"))"
  let p = test_player()
  let mut signals = 0
  let mut latest = 0.0
  p.observe_signals(
    Some((_, _, t, _) => {
      signals += 1
      latest = t
    }),
  )
  ignore(compile_mini_score(p, source).start())
  while p.state() is Playing {
    assert_eq(p.process(), None)
  }
  assert_eq(p.state(), Ended)
  ignore(render_pcm_blocks(p, 10))
  let before = latest
  compile_mini_score(p, "bpm(90);note(\"62\")").replace()
  p.set_tempo(@transport.Tempo(60.0))
  signals = 0
  let pcm = render_pcm_blocks(p, 375)
  assert_eq(p.state(), Ended)
  assert_eq(p.bpm(), 60.0)
  assert_eq(signals, 750)
  assert_true((latest - before - 1.0).abs() < 1.0e-12)
  assert_true(pcm.iter().any(s => s.abs() > 0.0001))
  p.play()
  assert_eq(p.process(), None)
  assert_true((p.cycle_position() - 128.0 / 192000.0).abs() < 1.0e-12)
}

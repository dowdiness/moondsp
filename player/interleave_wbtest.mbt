///|
test "prop: held cues keep equal and unequal players independent through arbitrary edits" {
  @qc.quick_check_fn_error(
    fn(seed : (Bool, Array[Byte])) raise {
      let size = [128, if seed.0 { 128 } else { 129 }]
      let players = [
        test_player(block_size=128),
        test_player(block_size=size[1]),
      ]
      let cues = players.map(p => {
        [
          tracked(p, "bpm(120);note(\"60\")"),
          tracked(p, "bpm(191);note(\"67\")"),
          tracked(
            p, "bpm(120);song(section(\"a\",1/256,note(\"60\")),part(\"p\",\"a\")).repeat()",
          ),
        ]
      })
      let index = [0, 0]
      let samples = [0, 0]
      let bpm = [120.0, 120.0]
      let paused = [false, false]
      for row in cues {
        row[0].start()
      }
      for op in seed.1 {
        let i = op.to_int() % 2
        let p = players[i]
        let n = op.to_int() / 2 % 9
        let j = n % 3
        if n < 3 {
          cues[i][j].start()
          assert_true(physical_equal(p, cues[i][j].player))
          index[i] = j
          samples[i] = 0
          bpm[i] = if j == 1 { 191.0 } else { 120.0 }
          paused[i] = false
        } else if n < 6 {
          let refused = try {
            cues[i][j].replace()
            false
          } catch {
            RestartRequired => true
            e => raise e
          }
          assert_eq(refused, (index[i] == 2) != (j == 2))
          if !refused {
            index[i] = j
            bpm[i] = if j == 1 { 191.0 } else { 120.0 }
          }
        } else if n == 6 {
          let refused = try {
            p.set_tempo(@transport.Tempo(350.0))
            false
          } catch {
            @scheduler.FitError::RepeatShorterThanBlock => true
            e => raise e
          }
          assert_eq(refused, index[i] == 2 && size[i] == 129)
          if !refused {
            bpm[i] = 350.0
          }
        } else if n == 7 {
          if paused[i] {
            p.play()
          } else {
            p.pause()
          }
          paused[i] = !paused[i]
        } else {
          assert_eq(p.process(), None)
          if !paused[i] {
            samples[i] += size[i]
          }
        }
        for k, q in players {
          assert_eq(q.sample_position(), samples[k].to_double())
          assert_eq(q.bpm(), bpm[k])
          assert_eq(q.state() is Paused, paused[k])
          assert_true(
            physical_equal(q.score().unwrap(), cues[k][index[k]].score()),
          )
        }
      }
      true
    },
    max_success=100,
  )
}

///|
test "a held short loop cannot obtain the finite replay proof at 1000 bpm" {
  let p = test_player(block_size=128)
  let short = tracked(
    p, "bpm(120);song(section(\"a\",1/256,note(\"60\")),part(\"p\",\"a\")).repeat()",
  )
  let once = tracked(
    p, "song(bpm(1000),section(\"a\",1/100,note(\"72\")),part(\"p\",\"a\"))",
  )
  once.start()
  assert_eq(p.process(), None)
  assert_eq(p.state(), Ended)
  assert_false(short.selection.playback.capture_end(@scheduler.EndPosition()))
  assert_true(
    raised(() => {
      ignore(short.selection.playback.with_tempo(@transport.Tempo(1000.0)))
    })
    is Some(@scheduler.FitError::RepeatShorterThanBlock),
  )
  short.replace()
  p.play()
  assert_eq(p.scheduler.bpm(), 120.0)
}

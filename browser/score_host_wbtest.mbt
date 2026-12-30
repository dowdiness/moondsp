///|
/// The text as a page without a draft sends it.
fn wire_of(text : String) -> String {
  ({ "schema": 2, "text": Json(text) } : Json).stringify()
}

///|
/// Compile `text` as the instance that never plays does.
fn compile_for_test(text : String) -> ScoreAnswer {
  compile_wire_for_test(wire_of(text))
}

///|
/// Send what was compiled to the instance that plays, which is the same one here.
fn send_for_test(
  restart~ : Bool,
  between~ : () -> Unit = () => (),
) -> ScoreAnswer {
  let words = [ for i in 0..<score_word_count() => score_word(i) ]
  score_words_expect(words.length())
  for word in words {
    score_word_push(word)
  }
  take_score(restart~, between)
}

///|
fn hear_for_test(blocks : Int32) -> Array[Double] raise {
  let heard = []
  for _ in 0..<blocks {
    assert_true(player_process())
    for i in 0..<128 {
      heard.push(player_left_sample(i) + 2.0 * player_right_sample(i))
    }
  }
  heard
}

///|
test "a page hears a score as a player in one program plays it" {
  fresh_store_for_test()
  assert_true(player_init_for_test())
  let (a, b) = (
    "bpm(180); note(\"c4 [e4 g4]\").s(\"bass\").gain(sine.range(0.2, 0.6)).room(0.3)",
    "bpm(150); stack(note(\"c4 g4\").s(\"bass\"), s(\"bd*4\").pan(0.2))",
  )
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    test_sounds,
  )
  let expected = []
  let hear = blocks => {
    for _ in 0..<blocks {
      assert_eq(player.process(), None)
      let { left, right, } = player.output()
      for i in 0..<128 {
        expected.push(left[i].to_double() + 2.0 * right[i].to_double())
      }
    }
  }
  player.compile(@mini.compile(a)).start()
  hear(300)
  player.compile(@mini.compile(b)).replace()
  hear(300)
  assert_eq(compile_for_test(a), Accepted)
  assert_eq(send_for_test(restart=true), Accepted)
  let heard = hear_for_test(300)
  assert_eq(compile_for_test(b), Accepted)
  assert_eq(send_for_test(restart=false), Accepted)
  assert_true(heard + hear_for_test(300) == expected)
  assert_true(expected.iter().any(y => y.abs() > 0.01))
  assert_eq(player_bpm(), 150.0)
}

///|
/// Read the sounds of `text` for the scores that follow, and give its score.
fn sounds_for_test(text : String) -> String raise {
  score_text_clear()
  for unit in text {
    score_text_push(unit.to_int())
  }
  assert_eq(score_sounds(), Accepted)
  @text.read(text, test_sounds, test_sounds.catalog()).score
}

///|
test "a text with sounds plays, and a change that lets the music go on is that change" {
  let beep = "sound beep(pitch, open = 2000) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }\n"
  let echo = "sound echo(signal, time) { output signal + 0.6 * self.ago(time).lpf(1500); }\n"
  let tune = "note(\"a4 ~ e5 a5\").s(\"beep\").open(\"500 4000\").echo(0.1)"
  let changed = (beep + echo).replace(old="saw", new="square") +
    tune.replace(old="0.1", new="0.05")
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    test_sounds,
  )
  let expected = []
  let hear = blocks => {
    for _ in 0..<blocks {
      assert_eq(player.process(), None)
      let { left, right, } = player.output()
      for i in 0..<128 {
        expected.push(left[i].to_double() + 2.0 * right[i].to_double())
      }
    }
  }
  let cue = (text : String) => {
    let { sounds, score, .. } = @text.read(
      text,
      test_sounds,
      test_sounds.catalog(),
    )
    player.compile(@mini.compile(score, catalog=sounds.catalog()), sounds~)
  }
  fresh_store_for_test()
  assert_true(player_init_for_test())
  assert_eq(compile_for_test(sounds_for_test(beep + echo + tune)), Accepted)
  assert_eq(send_for_test(restart=true), Accepted)
  cue(beep + echo + tune).start()
  let heard = hear_for_test(300)
  hear(300)
  let steps = []
  assert_eq(compile_for_test(sounds_for_test(changed)), Accepted)
  assert_eq(
    send_for_test(restart=false, between=() => {
      steps.push(())
      for _ in 0..<3 {
        ignore(player_process())
        for i in 0..<128 {
          heard.push(player_left_sample(i) + 2.0 * player_right_sample(i))
        }
      }
    }),
    Accepted,
  )
  assert_true(steps.length() >= 2)
  hear(3 * steps.length())
  cue(changed).replace()
  hear(300)
  assert_true(heard + hear_for_test(300) == expected)
  assert_true(expected.iter().any(y => y.abs() > 0.01))
  // The sounds of the text are gone with it, and the built-in ones are not.
  assert_eq(sounds_for_test("s(\"bd\")"), "s(\"bd\")")
  assert_eq(compile_for_test(tune), Problem)
  assert_eq(compile_for_test("s(\"bd\")"), Accepted)
}

///|
test "sounds with a mistake are refused, and those from before stay" {
  fresh_store_for_test()
  assert_true(player_init_for_test())
  let above = "sound it(pitch) { output sine(pitch) * decay(1); }"
  ignore(sounds_for_test(above))
  score_text_clear()
  for unit in above.replace(old="sine(pitch)", new="sine(pich)") {
    score_text_push(unit.to_int())
  }
  assert_eq(score_sounds(), Rejected)
  assert_true(playback_host.last_error.contains("pich"))
  assert_eq(compile_for_test("s(\"it\")"), Accepted)
}

///|
test "a sound with the name of a sample of the page is refused" {
  fresh_store_for_test()
  assert_true(player_init_for_test())
  sample_push_char('a'.to_int())
  assert_true(sample_layout_stage(0, 69))
  assert_true(sample_layout_commit(1))
  score_text_clear()
  for unit in "sound a() { output decay(1); }" {
    score_text_push(unit.to_int())
  }
  assert_eq(score_sounds(), Rejected)
  assert_true(playback_host.last_error.contains("duplicate sound name 'a'"))
  fresh_store_for_test()
}

///|
test "a page learns why a score is not played, and the old one goes on" {
  fresh_store_for_test()
  assert_true(player_init_for_test())
  assert_eq(compile_for_test("note(\"c4\")"), Accepted)
  assert_eq(send_for_test(restart=true), Accepted)
  // Beside a character that takes two units.
  assert_eq(compile_for_test("note(\"c4\").s(\"𝄞\")"), Problem)
  let problem = @json.parse(playback_host.last_error)
  guard problem is Object({ "kind": "mistake", "at": Number(at, ..), .. }) else {
    fail("not a mistake: \{playback_host.last_error}")
  }
  assert_true(at >= 13.0)
  score_text_clear()
  score_text_push('{'.to_int())
  assert_eq(score_compile(), Problem)
  assert_true(playback_host.last_error.contains("internal"))
  let song = "song(section(\"a\", 1, note(\"c4\")), part(\"1\", \"a\"))"
  assert_eq(compile_for_test(song), Accepted)
  assert_eq(send_for_test(restart=false), RestartRequired)
  assert_eq(playback_host.last_error, "song layout changed; restart required")
  assert_eq(player_mode(), Pattern)
  assert_eq(player_state(), 2)
}

///|
test "a song that has ended starts again without its text" {
  fresh_store_for_test()
  assert_true(player_init_for_test())
  let song = "bpm(240); song(section(\"a\", 1, note(\"c4 e4\")), part(\"1\", \"a\"))"
  assert_eq(compile_for_test(song), Accepted)
  assert_eq(send_for_test(restart=true), Accepted)
  let first = hear_for_test(300)
  ignore(hear_for_test(500))
  assert_eq(player_state(), 4)
  assert_eq(start_again(() => ()), Accepted)
  assert_eq(player_state(), 2)
  assert_true(hear_for_test(300) == first)
}

///|
test "a score names the samples that the page added" {
  let layout = () => {
    sample_clear_name()
    for unit in "mine" {
      sample_push_char(unit.to_int())
    }
    assert_true(sample_layout_stage(0, 60.0))
    assert_true(sample_layout_commit(1))
  }
  fresh_store_for_test()
  assert_true(player_init_for_test())
  assert_eq(compile_for_test("s(\"mine*4\")"), Problem)
  layout()
  assert_eq(compile_for_test("s(\"mine*4\")"), Accepted)
  assert_eq(send_for_test(restart=true), Accepted)
  assert_true(hear_for_test(100).iter().all(y => y == 0.0))
  let entry = sample_bank_count()
  assert_eq(sample_load_begin(entry, 4800, 1), 0)
  for _ in 0..<4800 {
    assert_eq(sample_load_append(0.5), 0)
  }
  assert_true(sample_load_commit())
  assert_true(hear_for_test(400).iter().any(y => y.abs() > 0.01))
}

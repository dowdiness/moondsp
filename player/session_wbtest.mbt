///|
const HELD_NOTE : String = "note(\"60\").slow(8)"

///|
const SILENT_PATTERN : String = "s(\"bd\").degradeBy(1)"

///|
test "mode and cycle status follow transport without sample-rate approximation" {
  let player = test_player()
  assert_true(player.score_kind() is None)
  assert_eq(player.cycle_position(), 0.0)
  assert_true(submit(player, "bpm(120); note(\"60\").slow(8)") is None)
  assert_true(player.score_kind() is Some(Pattern))
  assert_eq(player.cycle_position(), 0.0)
  assert_true(play(player) is None)
  render_blocks(player, 4)
  let before_tempo = player.cycle_position()
  assert_true(before_tempo > 0.0)
  assert_true(
    submit(player, "bpm(90); note(\"72\").slow(8)", restart=false) is None,
  )
  assert_true((player.cycle_position() - before_tempo).abs() < 0.000000000001)
  assert_true(pause(player) is None)
  let paused = player.cycle_position()
  render_blocks(player, 20)
  assert_eq(player.cycle_position(), paused)
  assert_true(play(player) is None)
  assert_true(submit(player, "bpm(90); note(\"72\").slow(8)") is None)
  assert_eq(player.cycle_position(), 0.0)
}

///|
test "finite Ended status reports the accepted song endpoint" {
  let player = test_player()
  let first = "song(section(\"a\",1/200,note(\"60\")),part(\"a1\",\"a\"))"
  assert_true(submit(player, first) is None)
  render_blocks(player, 4)
  assert_eq(player.state(), Ended)
  assert_true(player.score_kind() is Some(Song))
  assert_eq(player.cycle_position(), 0.005)
  assert_true(submit(player, "silence()", restart=false) is None)
  assert_eq(player.state(), Ended)
  assert_true(player.score_kind() is Some(Pattern))
  assert_eq(player.cycle_position(), 0.005)
  let second = "song(section(\"a\",1/100,note(\"72\")),part(\"a1\",\"a\"))"
  assert_true(submit(player, second, restart=false) is None)
  assert_eq(player.state(), Ended)
  assert_eq(player.cycle_position(), 0.005)
}

///|
test "update rejection preserves mode and cycle status" {
  let player = test_player()
  assert_true(submit(player, "note(\"60\").slow(8)") is None)
  assert_true(play(player) is None)
  render_blocks(player, 4)
  let before = player.cycle_position()
  assert_rejected(submit(player, "note(", restart=false))
  assert_true(player.score_kind() is Some(Pattern))
  assert_true((player.cycle_position() - before).abs() < 0.000000000001)
}

///|
test "update accepts before rendering but does not start Ready" {
  let player = test_player()
  assert_true(play(player) is Some(PlayError::NoSong))
  assert_true(pause(player) is Some(PlayError::NoSong))
  assert_true(submit(player, HELD_NOTE, restart=false) is None)
  assert_eq(player.state(), Ready)
  assert_accepted(player, HELD_NOTE)
  render_blocks(player, 8)
  assert_position(player, 0)
  assert_eq(output_energy(), 0.0)
  assert_true(play(player) is None)
  render_blocks(player, 1)
  assert_position(player, 128)
  assert_true(output_energy() > 0.01)
}

///|
test "a mid-note update does not replay the clipped onset" {
  let player = test_player()
  assert_true(submit(player, "note(\"60\").gain(0)") is None)
  render_blocks(player, 1)
  let next = "note(\"60\").gain(1)"
  assert_true(submit(player, next, restart=false) is None)
  assert_accepted(player, next)
  assert_position(player, 128)
  render_blocks(player, 748)
  assert_eq(output_energy(), 0.0)
  render_blocks(player, 2)
  assert_true(output_energy() > 0.01)
}

///|
test "invalid Restart cannot reset voices position or Current song" {
  let player = test_player()
  assert_true(submit(player, HELD_NOTE) is None)
  render_blocks(player, 8)
  assert_rejected(submit(player, "note("))
  assert_position(player, 1024)
  assert_accepted(player, HELD_NOTE)
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
  assert_true(submit(player, SILENT_PATTERN) is None)
  assert_position(player, 0)
  render_blocks(player, 1)
  assert_eq(output_energy(), 0.0)
}

///|
test "Pause freezes voices effects and transport exactly" {
  fn sequence(paused : Bool) -> Array[Double] raise {
    let player = test_player()
    assert_true(
      submit(player, "note(\"60\").slow(8).hold(0.1).room(1)") is None,
    )
    render_blocks(player, 20)
    if paused {
      assert_true(pause(player) is None)
      render_blocks(player, 100)
      assert_eq(output_energy(), 0.0)
      assert_position(player, 2560)
      assert_eq(player.state(), Paused)
      assert_true(play(player) is None)
    }
    let samples : Array[Double] = []
    for _ in 0..<40 {
      render_blocks(player, 1)
      for i in 0..<128 {
        samples.push(out_left.get(i).to_double())
      }
    }
    samples
  }
  assert_eq(sequence(true), sequence(false))
}

///|
test "paused Update commits tempo and Current song without advancing" {
  let player = test_player()
  assert_true(submit(player, HELD_NOTE) is None)
  render_blocks(player, 8)
  assert_true(pause(player) is None)
  let changed = "bpm(90); note(\"72\").slow(8)"
  assert_true(submit(player, changed, restart=false) is None)
  assert_accepted(player, changed)
  assert_tempo(player, 90.0)
  assert_position(player, 1024)
  let song = test_song(length=8, bpm=140)
  assert_true(submit(player, song, restart=false) is Some(RestartRequired))
  assert_accepted(player, changed)
  assert_tempo(player, 90.0)
  render_blocks(player, 10)
  assert_position(player, 1024)
  assert_eq(player.state(), Paused)
  assert_true(play(player) is None)
  render_blocks(player, 1)
  assert_position(player, 1152)
}

///|
test "an arrangement rejection changes neither tempo nor Current song" {
  let player = test_player()
  let original = test_song(length=8, bpm=120)
  let changed = test_song(length=9, bpm=90)
  assert_true(submit(player, original) is None)
  render_blocks(player, 4)
  assert_true(submit(player, changed, restart=false) is Some(RestartRequired))
  assert_position(player, 512)
  assert_tempo(player, 120.0)
  assert_accepted(player, original)
  assert_true(submit(player, changed) is None)
  assert_position(player, 0)
  assert_tempo(player, 90.0)
}

///|
test "Ended Update leaves tails and position while Play uses newest song" {
  let player = test_player()
  let finite = "song(section(\"a\",1/200,note(\"60\").release(1).room(1)),part(\"a1\",\"a\"))"
  assert_true(submit(player, finite) is None)
  render_blocks(player, 4)
  assert_eq(player.state(), Ended)
  assert_eq(player.sample_position(), 480.0)
  assert_true(submit(player, "silence()", restart=false) is None)
  assert_eq(player.state(), Ended)
  render_blocks(player, 10)
  assert_eq(player.sample_position(), 480.0)
  assert_true(output_energy() > 0.0)
  assert_true(play(player) is None)
  assert_position(player, 0)
  render_blocks(player, 1)
  assert_eq(output_energy(), 0.0)
}

///|
test "finite Play starts from its first onset again" {
  let player = test_player()
  assert_true(
    submit(player, "song(section(\"a\",1,note(\"60\")),part(\"a1\",\"a\"))")
    is None,
  )
  render_blocks(player, 1000)
  assert_eq(player.state(), Ended)
  assert_eq(output_energy(), 0.0)
  assert_true(play(player) is None)
  render_blocks(player, 2)
  assert_position(player, 256)
  assert_true(output_energy() > 0.01)
}

///|
test "reverting a routed edit installs the last score" {
  let player = test_player()
  assert_true(submit(player, "note(\"60\").slow(3)") is None)
  render_blocks(player, 1)
  assert_true(submit(player, "note(\"72\").slow(3)", restart=false) is None)
  assert_accepted(player, "note(\"72\").slow(3)")
  assert_true(submit(player, "note(\"60\").slow(3)", restart=false) is None)
  assert_accepted(player, "note(\"60\").slow(3)")
}

///|
test "workload rejection preserves the accepted song voices and all clocks" {
  let player = test_player()
  assert_true(submit(player, HELD_NOTE) is None)
  render_blocks(player, 1)
  let rejected = [
    "note(\"60\").fast(100000)", "note(\"60\").every(1000000,fast(100000))", "song(section(\"a\",1,s(\"bd(1,100000)\")),part(\"r\",\"a\"))",
    "note(\"60\").slow(1000000000).slow(1000000000)",
  ]
  for source in rejected {
    assert_rejected(submit(player, source, restart=false))
    assert_tempo(player, 120.0)
    assert_position(player, 128)
    assert_accepted(player, HELD_NOTE)
  }
  render_blocks(player, 1)
  assert_position(player, 256)
  assert_true(output_energy() > 0.01)
}

///|
test "unrepresentable finite endpoints reject before publication or restart" {
  let player = test_player(sample_rate=192000.0)
  let invalid = "bpm(0.001); song(section(\"a\",2000000000,silence()),part(\"p\",\"a\"))"
  assert_true(
    submit(player, invalid, restart=false)
    is Some(CompileError::Refused(Unfit(SongEndOutOfRange))),
  )
  assert_eq(player.state(), Empty)
  assert_true(submit(player, HELD_NOTE) is None)
  render_blocks(player, 8)
  assert_true(
    submit(player, invalid)
    is Some(CompileError::Refused(Unfit(SongEndOutOfRange))),
  )
  assert_position(player, 1024)
  assert_tempo(player, 120.0)
  assert_accepted(player, HELD_NOTE)
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
  let finite = "song(section(\"a\",1/2000,silence()),part(\"p\",\"a\"))"
  assert_true(submit(player, finite) is None)
  render_blocks(player, 2)
  assert_eq(player.state(), Ended)
  assert_rejected(submit(player, invalid, restart=false))
  assert_accepted(player, finite)
  assert_eq(player.state(), Ended)
}

///|
test "repeat admission rejects sub-block cycles without replacing music" {
  let player = test_player()
  assert_true(submit(player, HELD_NOTE) is None)
  render_blocks(player, 8)
  let too_short = "bpm(1000); song(section(\"a\",1/100000,silence()),part(\"p\",\"a\")).repeat()"
  assert_true(
    submit(player, too_short)
    is Some(CompileError::Refused(Unfit(RepeatShorterThanBlock))),
  )
  assert_position(player, 1024)
  assert_tempo(player, 120.0)
  assert_accepted(player, HELD_NOTE)
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
}

///|
test "one-block repeat is valid but faster source and demo tempos reject" {
  let player = test_player()
  let body = "song(section(\"a\",1/750,note(\"60\")),part(\"p\",\"a\")).repeat()"
  assert_true(submit(player, body) is None)
  render_blocks(player, 4)
  assert_eq(player.state(), Playing)
  assert_position(player, 512)
  assert_true(
    submit(player, "bpm(120.001); " + body, restart=false)
    is Some(CompileError::Refused(Unfit(RepeatShorterThanBlock))),
  )
  assert_true(
    set_tempo(player, 120.001) is Some(FitError::RepeatShorterThanBlock),
  )
  assert_tempo(player, 120.0)
  assert_accepted(player, body)
  render_blocks(player, 4)
  assert_position(player, 1024)
  assert_eq(player.state(), Playing)
}

///|
test "unterminated comments cannot publish source tempo or stop sounding voices" {
  let player = test_player()
  let original = "bpm(90); " + HELD_NOTE
  assert_true(submit(player, original) is None)
  render_blocks(player, 8)
  assert_rejected(submit(player, "bpm(120); note(\"64\") /*", restart=false))
  assert_accepted(player, original)
  assert_tempo(player, 90.0)
  assert_position(player, 1024)
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
}

///|
test "source material budget rejects future occurrences before publishing Ready" {
  let player = test_player()
  assert_true(submit(player, HELD_NOTE, restart=false) is None)
  let parts = [ for i in 0..<100 => "part(\"p\{i}\",\"a\")" ]
  let oversized = "song(section(\"a\",1,stack(note(\"60\"),note(\"62\"),note(\"64\")))," +
    parts.join(",") +
    ")"
  assert_rejected(submit(player, oversized, restart=false))
  assert_accepted(player, HELD_NOTE)
  assert_eq(player.state(), Ready)
  assert_position(player, 0)
  assert_true(play(player) is None)
  render_blocks(player, 1)
  assert_true(output_energy() > 0.01)
}

///|
/// Mean output energy per block over cycle `cycle`'s middle half, at 120 BPM
/// (750 blocks per cycle), rendering up to there.
fn cycle_energy(
  player : Player,
  rendered : Ref[Int32],
  cycle : Int32,
) -> Double raise {
  let begin = cycle * 750 + 188
  render_blocks(player, begin - rendered.val)
  let mut energy = 0.0
  for _ in 0..<375 {
    render_blocks(player, 1)
    energy = energy + output_energy()
  }
  rendered.val = begin + 375
  energy / 375.0
}

///|
test "a fade added by a live edit starts where the edit enters" {
  let player = test_player()
  let plain = "bpm(120); note(\"60 64\")"
  assert_true(submit(player, plain) is None)
  assert_true(play(player) is None)
  let rendered = Ref(0)
  let full = cycle_energy(player, rendered, 7)
  assert_true(full > 0.01)
  // The edit lands during cycle 8 and enters at cycle 9, after the material
  // has played for longer than the fade.
  render_blocks(player, 8 * 750 + 100 - rendered.val)
  rendered.val = 8 * 750 + 100
  assert_true(submit(player, plain + ".fadeOut(4)", restart=false) is None)
  let first = cycle_energy(player, rendered, 9)
  assert_true(first > full * 0.6)
  // Resubmitting the same text keeps the running fade.
  assert_true(submit(player, plain + ".fadeOut(4)", restart=false) is None)
  let middle = cycle_energy(player, rendered, 11)
  assert_true(middle < first * 0.7 && middle > full * 0.1)
  assert_true(cycle_energy(player, rendered, 14) < full * 0.001)
}

///|
test "an update that would leave started occurrences silent needs a restart" {
  let song = "song(section(\"a\",8,note(\"60\")),part(\"a1\",\"a\"))"
  for
    (before, after) in [
      // A started finite occurrence never joins midway: the song would be
      // silent, and the pattern it replaced would stop.
      ("note(\"50\")", song),
      // Repeating or not, and how long a repetition lasts, place every
      // occurrence anew.
      (song, song + ".repeat()"),
      (
        song + ".repeat()",
        "song(section(\"a\",6,note(\"60\")),part(\"a1\",\"a\")).repeat()",
      ),
      // Another part id places another occurrence.
      (song, "song(section(\"a\",8,note(\"60\")),part(\"a2\",\"a\"))"),
    ] {
    let player = test_player()
    assert_true(submit(player, before) is None)
    render_blocks(player, 4)
    assert_true(
      submit(player, after, restart=false) is Some(RestartRequired),
      msg=after,
    )
    assert_accepted(player, before)
  }
}

///|
test "names and content edits play on without a restart" {
  let song = "song(section(\"a\",8,note(\"60\")),part_id(\"p\",\"Intro\",\"a\"))"
  for
    after in [
      // The section's and the part's names are not where it plays.
      "song(section(\"b\",8,note(\"60\")),part_id(\"p\",\"Verse\",\"b\"))",
      // Another stacked member is new content, not another occurrence.
       "song(section(\"a\",8,stack(note(\"60\"),note(\"64\"))),part_id(\"p\",\"Intro\",\"a\"))",
      // New content for a started occurrence waits for the next Play.
       "song(section(\"a\",8,note(\"60\").fast(2)),part_id(\"p\",\"Intro\",\"a\"))",
    ] {
    let player = test_player()
    assert_true(submit(player, song) is None)
    render_blocks(player, 4)
    assert_true(submit(player, after, restart=false) is None, msg=after)
    assert_accepted(player, after)
    assert_position(player, 512)
  }
  // A pattern edit stays a pattern.
  let player = test_player()
  assert_true(submit(player, "note(\"50\")") is None)
  render_blocks(player, 4)
  assert_true(submit(player, "note(\"52 54\")", restart=false) is None)
}

///|
test "a score ends where its player reaches Ended" {
  let player = test_player()
  let cycle_samples = 48000L * 4L * 60L / 90L
  let song = player.compile(
    @mini.PlaybackInput::text(
      "song(bpm(90),section(\"a\",3/4,note(\"60\")),part(\"a1\",\"a\"))",
    ),
  )
  guard song.score().end() is Some(end_) else { fail("expected a finite song") }
  assert_eq(player.sample_at(song.score(), end_), Some(cycle_samples * 3L / 4L))
  assert_eq(
    player.sample_at(song.score(), @time.Rational::from_int(1)),
    Some(cycle_samples),
  )
  assert_eq(player.sample_at(song.score(), @time.Rational(-1L, 4L)), None)
  let slower = test_player(sample_rate=44100.0)
  assert_eq(
    slower.sample_at(song.score(), @time.Rational::from_int(1)),
    Some(44100L * 4L * 60L / 90L),
  )
  song.start()
  render_blocks(player, 96000 / 128 - 1)
  assert_eq(player.state(), Playing)
  render_blocks(player, 1)
  assert_eq(player.state(), Ended)
  assert_eq(player.sample_position(), (cycle_samples * 3L / 4L).to_double())
  let repeating = player.compile(
    @mini.PlaybackInput::text(
      "song(section(\"a\",1,note(\"60\")),part(\"a1\",\"a\")).repeat()",
    ),
  )
  assert_true(repeating.score().end() is None)
  assert_true(
    player.compile(@mini.PlaybackInput::text(HELD_NOTE)).score().end() is None,
  )
}

///|
test "a player renders blocks of its context's size" {
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let size = (seed % 256U).reinterpret_as_int() + 1
      let player = test_player(block_size=size)
      assert_eq(player.block_size(), size)
      let score = tracked(player, "note(\"60\").pan(-1)")
      score.start()
      assert_eq(player.process(), None)
      assert_eq(player.sample_position(), size.to_double())
      assert_eq(player.process(), None)
      assert_true(player.output().left()[size - 1].abs() > 0.0)
      assert_true(
        player.output().left()[size - 1].abs() >
        player.output().right()[size - 1].abs(),
      )
      player.pause()
      assert_eq(player.process(), None)
      assert_eq(player.sample_position(), (size * 2).to_double())
      for i in 0..<size {
        assert_eq(player.output().left()[i], 0.0)
        assert_eq(player.output().right()[i], 0.0)
      }
      true
    },
    max_success=40,
  )
}

///|
test "Ready and Ended replay the accepted tempo from zero after intervening renders" {
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let size = (seed % 128U).reinterpret_as_int() + 16
      let bpm = (seed % 181U).reinterpret_as_int() + 60
      let player = test_player(block_size=size)
      let score = tracked(
        player, "song(section(\"a\",1/200,note(\"60\")),part(\"a1\",\"a\"))",
      )
      score.replace()
      for _ in 0..<3 {
        assert_eq(player.process(), None)
      }
      for run in 0..<2 {
        let bpm = bpm + run * 31
        player.set_tempo(@transport.Tempo(bpm.to_double()))
        assert_true(physical_equal(player.score().unwrap(), score.score()))
        assert_eq(
          player.sample_at(score.score(), @time.Rational::from_int(1)),
          Some(96000L),
        )
        let end_sample = (57600 + bpm - 1) / bpm
        player.play()
        assert_eq(player.sample_position(), 0.0)
        assert_eq(player.bpm(), bpm.to_double())
        for _ in 0..<((end_sample + size - 1) / size) {
          assert_eq(player.process(), None)
        }
        assert_eq(player.state(), Ended)
        assert_eq(player.sample_position(), end_sample.to_double())
        for _ in 0..<3 {
          assert_eq(player.process(), None)
        }
      }
      true
    },
    max_success=40,
  )
}

///|
test "Playing and Paused tempo edits preserve position and the authored score" {
  @qc.quick_check_fn_error(
    (seed : UInt32) => {
      let player = test_player()
      let score = tracked(player, "bpm(90); note(\"60\").slow(8)")
      score.start()
      assert_eq(player.process(), None)
      for paused in [false, true] {
        if paused {
          player.pause()
        }
        let sample = player.sample_position()
        let cycle = player.cycle_position()
        let bpm = (seed % 181U).reinterpret_as_int().to_double() +
          (if paused { 71.0 } else { 183.0 })
        player.set_tempo(@transport.Tempo(bpm))
        assert_eq(player.bpm(), bpm)
        assert_eq(player.sample_position(), sample)
        assert_eq(player.cycle_position(), cycle)
        assert_true(physical_equal(player.score().unwrap(), score.score()))
        assert_eq(
          player.sample_at(score.score(), @time.Rational::from_int(1)),
          Some(128000L),
        )
        assert_eq(player.process(), None)
        assert_eq(
          player.sample_position(),
          sample + (if paused { 0.0 } else { 128.0 }),
        )
        let expected_cycle = cycle +
          (if paused { 0.0 } else { 128.0 * bpm / 11520000.0 })
        assert_true(
          (player.cycle_position() - expected_cycle).abs() < 0.000000000001,
        )
      }
      score.start()
      assert_eq(player.bpm(), 90.0)
      assert_eq(player.sample_position(), 0.0)
      true
    },
    max_success=40,
  )
}

///|
test "Ended takes a tempo change and plays the next score at it" {
  let player = test_player()
  let old_cue = tracked(
    player, "bpm(1000);song(section(\"tail\",1/10,silence()),part(\"tail\",\"tail\"))",
  )
  assert_eq(
    player.sample_at(old_cue.score(), old_cue.score().end().unwrap()),
    Some(1152L),
  )
  old_cue.start()
  for _ in 0..<9 {
    assert_eq(player.process(), None)
  }
  assert_eq(player.state(), Ended)
  let fast = @transport.Tempo::Tempo(999.983)
  let next = tracked(player, "silence()")
  next.replace()
  player.set_tempo(fast)
  assert_eq(player.state(), Ended)
  assert_eq(player.bpm(), 999.983)
  assert_eq(player.process(), None)
  player.play()
  assert_eq(player.sample_position(), 0.0)
  assert_eq(player.bpm(), 999.983)
  assert_eq(player.process(), None)
}

///|
test "each operation reports a sticky fault in its own error type and silences output" {
  let player = test_player()
  let score = tracked(player, HELD_NOTE)
  let reason = TransportExhausted
  score.start()
  assert_eq(player.process(), None)
  player.session = Fault(reason)
  assert_eq(player.process(), Some(reason))
  assert_eq(player.process(), Some(reason))
  for i in 0..<player.block_size() {
    assert_eq(player.output().left()[i], 0.0)
    assert_eq(player.output().right()[i], 0.0)
  }
  assert_true(
    raised(() => player.play()) is Some(PlayError::Faulted(r)) && r == reason,
  )
  assert_true(
    raised(() => player.pause()) is Some(PlayError::Faulted(r)) && r == reason,
  )
  assert_true(
    raised(() => score.start()) is Some(StartError::StartFaulted(r)) &&
    r == reason,
  )
  assert_true(
    raised(() => score.replace()) is Some(ReplaceError::Faulted(r)) &&
    r == reason,
  )
  assert_eq(player.state(), Fault)
}

///|
#derive(Debug)
priv struct FastBpm(Int32)

///|
impl @cqc.Arbitrary for FastBpm with fn arbitrary(size, rs) {
  FastBpm(@cqc.int_range(500, 1000, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for FastBpm with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 500)
  .filter(d => d >= 0)
  .map(d => FastBpm(500 + d))
}

///|
#derive(Debug)
priv struct ShortSectionDen(Int32)

///|
impl @cqc.Arbitrary for ShortSectionDen with fn arbitrary(size, rs) {
  ShortSectionDen(@cqc.int_range(50, 199, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for ShortSectionDen with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 50)
  .filter(d => d >= 0)
  .map(d => ShortSectionDen(50 + d))
}

///|
#derive(Debug)
priv struct ExtraBlocks(Int32)

///|
impl @cqc.Arbitrary for ExtraBlocks with fn arbitrary(size, rs) {
  ExtraBlocks(@cqc.int_range(2, 11, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for ExtraBlocks with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2)
  .filter(d => d >= 0)
  .map(d => ExtraBlocks(2 + d))
}

///|
#derive(Debug)
priv struct SessionMidiPitch(Int32)

///|
impl @cqc.Arbitrary for SessionMidiPitch with fn arbitrary(size, rs) {
  SessionMidiPitch(@cqc.int_range(48, 83, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SessionMidiPitch with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 48)
  .filter(d => d >= 0)
  .map(d => SessionMidiPitch(48 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct FiniteSessionCase {
  bpm : FastBpm
  den : ShortSectionDen
  extra_blocks : ExtraBlocks
  pitch : SessionMidiPitch
}

///|
fn FiniteSessionCase::source(self : FiniteSessionCase) -> String {
  "song(bpm(\{self.bpm.0}),section(\"a\",1/\{self.den.0},note(\"\{self.pitch.0}\")),part(\"a1\",\"a\"))"
}

///|
test "Ended finite song stops advancing transport clock and never faults" {
  @cqc.check(
    (c : FiniteSessionCase) => {
      let player = test_player()
      assert_true(submit(player, c.source()) is None)
      for _ in 0..<200 {
        assert_eq(player.process(), None)
        if player.state() == Ended && player.scheduler.active_note_count() == 0 {
          break
        }
      }
      assert_eq(player.state(), Ended)
      assert_eq(player.scheduler.active_note_count(), 0)
      let frozen = player.scheduler.sample_counter()
      for _ in 0..<c.extra_blocks.0 {
        assert_eq(player.process(), None)
        assert_eq(player.state(), Ended)
        assert_eq(player.scheduler.sample_counter(), frozen)
      }
      player.play()
      assert_eq(player.state(), Playing)
      assert_eq(player.process(), None)
      assert_true(player.scheduler.sample_counter() > 0L)
      true
    },
    observe=c => {
      [
        @cqc.classify(c.bpm.0 >= 800, "high bpm >= 800"),
        @cqc.classify(c.den.0 >= 120, "short section den >= 120"),
      ]
    },
    counterexample_context=c => c.source(),
    count=10,
  )
}

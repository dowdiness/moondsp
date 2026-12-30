///|
test "Player::compile accepts @score.Pattern and supports live replace" {
  let player = test_player()
  let phrase1 = @score.sequence([@score.note(60.0), @score.note(64.0)])
  let phrase2 = @score.sequence([@score.note(67.0), @score.note(72.0)])
  let cue1 = player.compile(@song.from_pattern(phrase1))
  assert_eq(cue1.score().kind(), Pattern)
  assert_eq(cue1.score().end(), None)
  cue1.start()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)
  let pos = player.sample_position()
  assert_true(pos > 0.0)
  let cue2 = player.compile(@song.from_pattern(phrase2))
  cue2.replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.sample_position(), pos)
  assert_eq(player.process(), None)
}

///|
test "Player::compile accepts @timeline.Timeline, multi-layer sections, and @timeline.RepeatingTimeline" {
  let player = test_player()
  let layer_a = @timeline.SectionLayer(
    id=@identity.SectionLayerId::from_string("melody"),
    content=@score.sequence([@score.note(60.0), @score.note(67.0)]),
  )
  let layer_b = @timeline.SectionLayer(
    id=@identity.SectionLayerId::from_string("drums"),
    content=@score.sequence([@score.sound("bd"), @score.sound("sd")]),
  )
  let multi = @timeline.Section::Section(
    id=@identity.SectionId::from_name("groove"),
    duration=@time.Rational::from_int(1),
    layers=[layer_a, layer_b],
  )
  let verse = @timeline.section(
    "verse",
    @score.sequence([@score.note(60.0), @score.note(67.0)]),
    cycles=2,
  )
  let song1 = @timeline.arrange([multi, verse], bpm=132.0)
  let cue1 = player.compile(@song.from_timeline(song1))
  assert_eq(cue1.score().kind(), Song)
  assert_eq(cue1.score().bpm(), 132.0)
  assert_eq(cue1.score().end(), Some(@time.Rational::from_int(3)))
  cue1.start()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)

  // Live replace with an updated arrangement at a new tempo
  let verse2 = @timeline.section(
    "verse",
    @score.sequence([@score.note(62.0), @score.note(69.0)]),
    cycles=2,
  )
  let song2 = @timeline.arrange([multi, verse2], bpm=140.0)
  let cue2 = player.compile(@song.from_timeline(song2))
  assert_eq(cue2.score().bpm(), 140.0)
  cue2.replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)

  // Repeating song has no finite end and can be started and replaced
  let rep_player = test_player()
  let rep_cue = rep_player.compile(@song.from_timeline(song1, repeat=true))
  assert_eq(rep_cue.score().kind(), Song)
  assert_eq(rep_cue.score().end(), None)
  assert_eq(rep_cue.score().bpm(), 132.0)
  rep_cue.start()
  assert_eq(rep_player.process(), None)
  rep_player.compile(@song.from_timeline(song2, repeat=true)).replace()
  assert_eq(rep_player.state(), Playing)
}

///|
test "Player::compile supports cross-source live replace between Mini text and @score.Pattern" {
  let player = test_player()
  player.compile(@mini.compile("note(\"60\")")).start()
  assert_eq(player.process(), None)
  player.compile(@song.from_pattern(@score.note(67.0))).replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)
  player.compile(@mini.compile("note(\"72\")")).replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)
}

///|
test "replacing Pattern with Song or vice versa is refused with RestartRequired" {
  let player = test_player()
  player.compile(@song.from_pattern(@score.note(60.0))).start()
  let song = @timeline.arrange([
    @timeline.section("a", @score.note(60.0), cycles=1),
  ])
  try player.compile(@song.from_timeline(song)).replace() catch {
    ReplaceError::RestartRequired => ()
    other => raise other
  } noraise {
    _ => fail("expected RestartRequired when replacing Pattern with Song")
  }
}

///|
test "Player::compile collects and loads samples that a pattern plays" {
  let base = @palette.Catalog::standard()
  let sample = base.samples()[0]
  let phrase = @score.stack([
    @score.play(sample.sound),
    @score.play(sample.sound, pitch=sample.sound.root.midi + 7.0),
  ])
  // Without a loader, start fails with Missing(sample)
  let no_loader = test_player(catalog=base)
  let cue = no_loader.compile(@song.from_pattern(phrase))
  assert_eq(cue.samples().length(), 1)
  assert_eq(cue.samples()[0], sample)
  try cue.start() catch {
    StartError::Sample(Missing(missing)) => assert_eq(missing, sample)
    other => raise other
  } noraise {
    _ => fail("expected Missing sample error without loader")
  }
}

///|
test "Player::compile rejects foreign catalog sample, opaque snapshot, and over-limit DAG" {
  let base = @palette.Catalog::standard()
  let extended = base.add_sample(
    "foreign_fx",
    root=try! @moondsp.RootPitch(60.0),
  )
  let foreign_sample = extended.find("foreign_fx").unwrap()
  let player = test_player(catalog=base)

  // Foreign sample not in player's catalog
  try
    ignore(
      player.compile(
        @song.from_pattern(@score.play(foreign_sample), catalog=base),
      ),
    )
  catch {
    @song.SongProblem::Invalid(_, _) => ()
    other => raise other
  } noraise {
    _ => fail("expected foreign sample to be rejected")
  }

  // Exponential stack DAG over-limit refusal (must not eagerly expand or hang)
  let mut dag = @score.note(60.0)
  for _ in 0..<20 {
    dag = @score.stack([dag, dag])
  }
  try ignore(player.compile(@song.from_pattern(dag))) catch {
    @song.SongProblem::OverLimit(_) => ()
    other => raise other
  } noraise {
    _ => fail("expected exponential DAG to be rejected with OverLimit")
  }

  // Excessive query expansion over-limit refusal
  try
    ignore(player.compile(@song.from_pattern(@score.note(60.0).fast(1000000))))
  catch {
    CompileError::Source(OverLimit(_)) | @song.SongProblem::OverLimit(_) => ()
    other => raise other
  } noraise {
    _ => fail("expected extreme fast() to be rejected with OverLimit")
  }
}

///|
test "same-named distinct sections retain their own samples in Cue::samples()" {
  let base = @palette.Catalog::standard()
  let sample = base.samples()[0]
  let song = @timeline.arrange(
    [
      @timeline.section("A", @score.rest()),
      @timeline.section("A", @score.play(sample.sound)),
    ],
    bpm=144.0,
  )
  let player = test_player(catalog=base)
  let cue = player.compile(@song.from_timeline(song))
  assert_eq(cue.samples().length(), 1)
  assert_eq(cue.samples()[0], sample)
}

///|
test "untracked programmatic scores do not notify observe_onsets" {
  let player = test_player()
  let observed : Array[Int64] = []
  player.observe_onsets(Some((_, onset) => observed.push(onset.epoch())))

  // Programmatic pattern plays audio but emits zero onset notifications
  player.compile(@song.from_pattern(@score.note(60.0))).start()
  assert_eq(player.process(), None)
  assert_eq(observed.length(), 0)

  // Mini text still notifies observe_onsets with a valid positive epoch
  player.compile(@mini.compile("note(\"60\")")).start()
  assert_eq(player.process(), None)
  assert_true(observed.length() >= 1)
  assert_true(observed[0] > 0L)
}

///|
test "parsed Mini patterns and songs request only actually heard samples" {
  let text = "note(\"C4\").s(\"burst piano_c4\")"
  let song_text =
    #|song(section("a", 1, note("C4").s("burst piano_c4")), part("p", "a"))
  let catalog = @palette.Catalog::standard()
  let burst = catalog.sample(catalog.find("burst").unwrap()).unwrap()
  let store = @moondsp.SampleStore(
    max_entries=@palette.SAMPLE_ENTRIES,
    max_frames=FrameCount(64),
    capacity=ScalarCount(64),
  )
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
    samples=store,
  )
  let sounds = @sound_bank.Sounds(
    instrument=drums_and(i => test_voice(i).to_patch()),
    sampler=() => default_test_sampler.to_patch(),
  )
  let player = Player(
    ctx,
    sounds,
    missing_samples=Loaded(sample => {
      guard sample == burst else {
        fail("unexpected sample load: " + sample.sound.name())
      }
      assert_true(
        ctx.samples.register(
          id=sample.sound.slot,
          FixedArray::make(64, (0.25 : Float)),
          layout=Mono,
          root_pitch=sample.sound.root,
        )
        is None,
      )
    }),
  )

  let cue_text = player.compile(@mini.compile(text))
  let cue_pat = player.compile(@song.from_pattern(@mini.parse(text)))
  let cue_song = player.compile(
    @song.from_timeline(@mini.parse_song(song_text)),
  )
  assert_eq(cue_text.samples().to_owned(), [burst])
  assert_eq(cue_pat.samples().to_owned(), [burst])
  assert_eq(cue_song.samples().to_owned(), [burst])

  // Starting playback must succeed when only `burst` is loadable.
  cue_pat.start()
  assert_eq(player.process(), None)
  cue_song.start()
  assert_eq(player.process(), None)
}

///|
test "Cue::samples requests every sample that plays under degrade, loopCycle, ply, and slice (#751)" {
  let catalog = @palette.Catalog::standard()
  let ping = catalog.sample(catalog.find("ping").unwrap()).unwrap()
  let cases = [
    "note(\"60?\").s(\"ping\").loopCycle(3)", "s(\"ping?\").loopCycle(3)", "note(\"60\").s(\"ping\").slow(2).loopCycle(1).ply(2)",
    "note(\"60\").slice(2, \"0 1\").s(\"bass ping\")",
  ]
  for text in cases {
    let store = @moondsp.SampleStore(
      max_entries=@palette.SAMPLE_ENTRIES,
      max_frames=FrameCount(64),
      capacity=ScalarCount(64),
    )
    let ctx = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
      samples=store,
    )
    // Silence synth instruments so peak > 0.0 strictly proves the loaded sample sounded.
    let sounds = @sound_bank.Sounds(
      instrument=drums_and(i => { ..test_voice(i), level: 0.0, }.to_patch()),
      sampler=() => default_test_sampler.to_patch(),
    )
    let loaded : Array[String] = []
    let player = Player(
      ctx,
      sounds,
      missing_samples=Loaded(sample => {
        loaded.push(sample.sound.name())
        assert_true(
          ctx.samples.register(
            id=sample.sound.slot,
            FixedArray::make(64, (0.25 : Float)),
            layout=Mono,
            root_pitch=sample.sound.root,
          )
          is None,
        )
      }),
    )
    let cue = player.compile(@mini.compile(text))
    assert_eq(cue.samples().to_owned(), [ping], msg=text)
    cue.start()
    assert_eq(loaded, ["ping"], msg=text)
    let mut peak : Float = 0.0
    for _ in 0..<750 {
      assert_eq(player.process(), None)
      for i in 0..<128 {
        let v = player.output().left[i].abs()
        if v > peak {
          peak = v
        }
      }
    }
    assert_true(peak > (0.0 : Float), msg="expected audible output for " + text)
  }
}

///|
test "a player whose samples come later plays them from the note after they came" {
  let catalog = @palette.Catalog::standard()
  let ping = catalog.sample(catalog.find("ping").unwrap()).unwrap()
  let player = () => {
    let store = @moondsp.SampleStore(
      max_entries=@palette.SAMPLE_ENTRIES,
      max_frames=FrameCount(64),
      capacity=ScalarCount(64),
    )
    let ctx = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
      samples=store,
    )
    let sounds = @sound_bank.Sounds(
      instrument=drums_and(i => test_voice(i).to_patch()),
      sampler=() => default_test_sampler.to_patch(),
    )
    Player(ctx, sounds, missing_samples=Silent)
  }
  let install = (player : Player) => {
    assert_true(
      player.context.samples.register(
        id=ping.sound.slot,
        FixedArray::make(64, (0.25 : Float)),
        layout=Mono,
        root_pitch=ping.sound.root,
      )
      is None,
    )
  }
  let play = (player : Player, blocks : Int32) => {
    [
      for _ in 0..<blocks => {
        assert_eq(player.process(), None)
        player.output().left.to_owned()
      }
    ]
  }
  let is_silent = (blocks : Array[Array[Float]]) => {
    blocks.iter().all(block => block.iter().all(y => y == 0.0))
  }
  // A cycle is 750 blocks, so the second note starts in block 375.
  let score = "s(\"ping ping\")"
  let (late, ready) = (player(), player())
  install(ready)
  ready.compile(@mini.compile(score)).start()
  assert_false(is_silent(play(ready, 375)))
  let expected = play(ready, 100)
  assert_false(is_silent(expected))
  late.compile(@mini.compile(score)).start()
  assert_true(is_silent(play(late, 300)))
  // Pausing, playing on and a change do not ask for it either.
  late.pause()
  late.play()
  late.compile(@mini.compile(score)).replace()
  install(late)
  assert_true(is_silent(play(late, 75)))
  assert_true(play(late, 100) == expected)
}

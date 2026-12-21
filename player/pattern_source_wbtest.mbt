///|
test "Player::compile accepts @score.Pattern and supports live replace" {
  let player = test_player()
  let phrase1 = @score.sequence([@score.note(60.0), @score.note(64.0)])
  let phrase2 = @score.sequence([@score.note(67.0), @score.note(72.0)])
  let cue1 = player.compile(phrase1)
  assert_eq(cue1.score().kind(), Pattern)
  assert_eq(cue1.score().end(), None)
  cue1.start()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)
  let pos = player.sample_position()
  assert_true(pos > 0.0)
  let cue2 = player.compile(phrase2)
  cue2.replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.sample_position(), pos)
  assert_eq(player.process(), None)
}

///|
test "Player::compile accepts @song.Song, multi-layer sections, and @song.RepeatingSong" {
  let player = test_player()
  let layer_a = @song.SectionLayer(
    id=@identity.SectionLayerId::from_string("melody"),
    content=@score.sequence([@score.note(60.0), @score.note(67.0)]),
  )
  let layer_b = @song.SectionLayer(
    id=@identity.SectionLayerId::from_string("drums"),
    content=@score.sequence([@score.hit(Bd), @score.hit(Sd)]),
  )
  let multi = @song.Section::Section(
    id=@identity.SectionId::from_name("groove"),
    length_cycles=@time.Rational::from_int(1),
    layers=[layer_a, layer_b],
  )
  let verse = @song.section(
    "verse",
    @score.sequence([@score.note(60.0), @score.note(67.0)]),
    cycles=2,
  )
  let song1 = @song.arrange([multi, verse], bpm=132.0)
  let cue1 = player.compile(song1)
  assert_eq(cue1.score().kind(), Song)
  assert_eq(cue1.score().bpm(), 132.0)
  assert_eq(cue1.score().end(), Some(@time.Rational::from_int(3)))
  cue1.start()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)

  // Live replace with an updated arrangement at a new tempo
  let verse2 = @song.section(
    "verse",
    @score.sequence([@score.note(62.0), @score.note(69.0)]),
    cycles=2,
  )
  let song2 = @song.arrange([multi, verse2], bpm=140.0)
  let cue2 = player.compile(song2)
  assert_eq(cue2.score().bpm(), 140.0)
  cue2.replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)

  // Repeating song has no finite end and can be started and replaced
  let rep_player = test_player()
  let rep_cue = rep_player.compile(song1.repeat())
  assert_eq(rep_cue.score().kind(), Song)
  assert_eq(rep_cue.score().end(), None)
  assert_eq(rep_cue.score().bpm(), 132.0)
  rep_cue.start()
  assert_eq(rep_player.process(), None)
  rep_player.compile(song2.repeat()).replace()
  assert_eq(rep_player.state(), Playing)
}

///|
test "Player::compile supports cross-source live replace between Mini text and @score.Pattern" {
  let player = test_player()
  player.compile("note(\"60\")").start()
  assert_eq(player.process(), None)
  player.compile(@score.note(67.0)).replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)
  player.compile("note(\"72\")").replace()
  assert_eq(player.state(), Playing)
  assert_eq(player.process(), None)
}

///|
test "replacing Pattern with Song or vice versa is refused with RestartRequired" {
  let player = test_player()
  player.compile(@score.note(60.0)).start()
  let song = @song.arrange([@song.section("a", @score.note(60.0), cycles=1)])
  try player.compile(song).replace() catch {
    ReplaceError::RestartRequired => ()
    other => raise other
  } noraise {
    _ => fail("expected RestartRequired when replacing Pattern with Song")
  }
}

///|
test "Player::compile collects and loads samples for @score.sample" {
  let base = @sound.Catalog::standard()
  let sample = base.samples()[0]
  let phrase = @score.stack([
    @score.sample(sample),
    @score.sample(sample, pitch=sample.root_pitch().midi() + 7.0),
  ])
  // Without a loader, start fails with Missing(sample)
  let no_loader = test_player(catalog=base)
  let cue = no_loader.compile(phrase)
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
  let base = @sound.Catalog::standard()
  let extended = base
    .add(
      name=@sound.SampleName::parse("foreign_fx").unwrap(),
      root=try! @moondsp.RootPitch(60.0),
    )
    .unwrap()
  let foreign_sample = extended.resolve("foreign_fx").unwrap()
  let player = test_player(catalog=base)

  // Foreign sample not in player's catalog
  try player.compile(@score.sample(foreign_sample)) catch {
    CompileError::Source(Mistake(_, _)) => ()
    other => raise other
  } noraise {
    _ => fail("expected foreign sample to be rejected")
  }

  // Exponential stack DAG over-limit refusal (must not eagerly expand or hang)
  let mut dag = @score.note(60.0)
  for _ in 0..<20 {
    dag = @score.stack([dag, dag])
  }
  try player.compile(dag) catch {
    CompileError::Source(OverLimit(_)) => ()
    other => raise other
  } noraise {
    _ => fail("expected exponential DAG to be rejected with OverLimit")
  }

  // Excessive query expansion over-limit refusal
  try player.compile(@score.note(60.0).fast(1000000)) catch {
    CompileError::Source(OverLimit(_)) => ()
    other => raise other
  } noraise {
    _ => fail("expected extreme fast() to be rejected with OverLimit")
  }
}

///|
test "same-named distinct sections retain their own samples in Cue::samples()" {
  let base = @sound.Catalog::standard()
  let sample = base.samples()[0]
  let song = @song.arrange(
    [
      @song.section("A", @score.rest()),
      @song.section("A", @score.sample(sample)),
    ],
    bpm=144.0,
  )
  let player = test_player(catalog=base)
  let cue = player.compile(song)
  assert_eq(cue.samples().length(), 1)
  assert_eq(cue.samples()[0], sample)
}

///|
test "untracked programmatic scores do not notify observe_onsets" {
  let player = test_player()
  let observed : Array[Int64] = []
  player.observe_onsets(Some((_, onset) => observed.push(onset.epoch())))

  // Programmatic pattern plays audio but emits zero onset notifications
  player.compile(@score.note(60.0)).start()
  assert_eq(player.process(), None)
  assert_eq(observed.length(), 0)

  // Mini text still notifies observe_onsets with a valid positive epoch
  player.compile("note(\"60\")").start()
  assert_eq(player.process(), None)
  assert_true(observed.length() >= 1)
  assert_true(observed[0] > 0L)
}

///|
test "parsed Mini patterns and songs request only actually heard samples" {
  let text = "note(\"C4\").s(\"burst piano_c4\")"
  let song_text =
    #|song(section("a", 1, note("C4").s("burst piano_c4")), part("p", "a"))
  let catalog = @sound.Catalog::standard()
  let burst = catalog.resolve("burst").unwrap()
  let store = @moondsp.SampleStore(
    max_entries=@sound.SAMPLE_ENTRIES,
    max_frames=FrameCount(64),
    capacity=ScalarCount(64),
  )
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
    samples=store,
  )
  let sounds = Sounds(
    drum=test_drum,
    instrument=i => test_voice(i).to_patch(),
    sampler=() => default_test_sampler.to_patch(),
  )
  let player = Player(ctx, sounds, load_sample=sample => {
    guard sample == burst else {
      fail("unexpected sample load: " + sample.name())
    }
    assert_true(
      ctx
      .samples()
      .register(
        id=sample.number(),
        FixedArray::make(64, (0.25 : Float)),
        layout=Mono,
        root_pitch=sample.root_pitch(),
      )
      is None,
    )
  })

  let cue_text = player.compile(text)
  let cue_pat = player.compile(@mini.parse(text))
  let cue_song = player.compile(@mini.parse_song(song_text))
  assert_eq(cue_text.samples().to_owned(), [burst])
  assert_eq(cue_pat.samples().to_owned(), [burst])
  assert_eq(cue_song.samples().to_owned(), [burst])

  // Starting playback must succeed when only `burst` is loadable.
  cue_pat.start()
  assert_eq(player.process(), None)
  cue_song.start()
  assert_eq(player.process(), None)
}

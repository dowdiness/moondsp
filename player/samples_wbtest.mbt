///|
/// A player whose recordings are one byte: the level that they hold for `frames`. `loads`
/// has the names in the order in which they were asked for.
fn level_player(
  loads : Array[String],
  frames~ : Int32 = 4800,
  entries~ : Int32 = ENTRIES,
  during_load~ : () -> Unit raise = () => (),
) -> Player raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000),
    block_size=128,
    samples=@moondsp.SampleStore(
      max_entries=entries,
      max_frames=FrameCount(frames),
      capacity=ScalarCount(0),
    ),
  )
  let sounds = @sound_bank.Sounds(
    instrument=drums_and(i => test_voice(i).to_patch()),
    sampler=() => {
      @sound_bank.VoicePatch::build(voices=4, b => {
        b
        .sample_player(
          number=b.bind(SampleNumber),
          pitch=b.bind(Note),
          speed=b.bind(Speed),
          loop_samples=b.bind(LoopCycles),
        )
        .mixdown()
      })
    },
  )
  Player(
    ctx,
    sounds,
    samples=Loaded(sample => {
      loads.push(sample.sound.name())
      during_load()
      guard sample.waveform is File({ bytes, .. }) else { return None }
      let level = Float::from_int(bytes[0].to_int()) / 128
      Some({ values: FixedArray::make(frames, level), layout: Mono, })
    }),
  )
}

///|
fn holding(
  levels : Array[(String, Byte)],
) -> @palette.Catalog raise @palette.DeclarationError {
  for each in levels; catalog = @palette.Catalog::standard() {
    let (name, level) = each
    continue catalog.add_recording(name, Bytes::make(1, level), root="C4")
  } nobreak {
    catalog
  }
}

///|
fn level_cue(
  player : Player,
  text : String,
  levels : Array[(String, Byte)],
) -> Cue raise {
  player.compile(@mini.compile(text, catalog=holding(levels)))
}

///|
/// The level at the end of the next block, in units of one byte.
fn heard_level(player : Player) -> Double raise {
  assert_eq(player.process(), None)
  let level = player.output().left[127].to_double() / OUTPUT_GAIN.to_double()
  (level * 2.0.sqrt() * 128.0).round()
}

///|
/// Up to the frame, a multiple of the block.
fn play_until(player : Player, frame : Int64) -> Unit raise {
  while player.scheduler.sample_counter() < frame {
    assert_eq(player.process(), None)
  }
}

///|
test "another recording under the same name plays from the next note on" {
  let loads = []
  let player = level_player(loads, frames=9600)
  let text = "bpm(240); s(\"air*2\")"
  level_cue(player, text, [("air", b'\x40')]).start()
  assert_eq(heard_level(player), 64.0)
  let store = player.context.samples
  for level in ([b'\x20', b'\x10', b'\x08'] : Array[Byte]) {
    level_cue(player, text, [("air", level)]).replace()
    // The note that sounds has its old recording.
    assert_eq(heard_level(player), 64.0)
  }
  // The first ends, so nothing holds it any more.
  play_until(player, 24064L)
  assert_eq(heard_level(player), 8.0)
  level_cue(player, text, [("air", b'\x04')]).replace()
  assert_eq(heard_level(player), 8.0)
  let grown = store.scalar_capacity().0
  for i in 0..<100 {
    level_cue(player, text, [("air", (i % 2 + 1).to_byte())]).replace()
    ignore(heard_level(player))
  }
  // Recordings that nothing plays give up their memory.
  assert_true(store.scalar_capacity().0 <= grown + 9600)
}

///|
test "songs share a recording wherever it is in their catalogs" {
  let loads = []
  let player = level_player(loads)
  let (air, sea, sun) : ((String, Byte), (String, Byte), (String, Byte)) = (
    ("air", b'\x40'),
    ("sea", b'\x20'),
    ("sun", b'\x10'),
  )
  let a = level_cue(player, "s(\"air\")", [air, sea])
  let b = level_cue(player, "s(\"[sea,air]\")", [sun, sea, air])
  a.start()
  assert_eq(heard_level(player), 64.0)
  b.start()
  assert_eq(heard_level(player), 96.0)
  a.start()
  assert_eq(heard_level(player), 64.0)
  b.start()
  assert_eq(heard_level(player), 96.0)
  assert_eq(loads, ["air", "sea"])
}

///|
test "one player plays more songs than its store has entries" {
  let loads = []
  let player = level_player(loads, frames=256)
  let first = level_cue(player, "s(\"own\")", [("own", b'\x40')])
  first.start()
  assert_eq(heard_level(player), 64.0)
  for i in 0..<300 {
    let name = "own_\{i}"
    let level = (i % 100 + 1).to_byte()
    level_cue(player, "s(\"\{name}\")", [(name, level)]).start()
    assert_eq(heard_level(player), level.to_double())
  }
  // It is asked for again: it had to go in the meantime.
  first.start()
  assert_eq(heard_level(player), 64.0)
  assert_eq(loads.length(), 302)
  player.process() |> ignore
  player.pause()
  player.play()
}

///|
test "a note that waits for the next block keeps its recording through two changes" {
  let player = level_player([])
  // The note is at 127.5 samples, which rounds to the next block.
  level_cue(
    player,
    "song(bpm(120),section(\"a\",1/192000,s(\"air\")),part(\"p\",\"a\",255/192000))",
    [("air", b'\x40')],
  ).start()
  assert_eq(player.process(), None)
  assert_eq(player.state(), Ended)
  for level in ([b'\x20', b'\x10'] : Array[Byte]) {
    level_cue(player, "s(\"air\")", [("air", level)]).replace()
  }
  assert_eq(heard_level(player), 64.0)
}

///|
test "a store without room refuses the cue, and what plays goes on" {
  let player = level_player([], entries=2)
  level_cue(player, "s(\"a\")", [("a", b'\x40')]).start()
  assert_eq(heard_level(player), 64.0)
  let cue = level_cue(player, "s(\"[b,c]\")", [("b", b'\x20'), ("c", b'\x10')])
  let refused = raised(() => cue.replace())
  assert_true(
    refused is Some(ReplaceError::Sample(Refused(sample, Limit(Entries)))) &&
    sample.sound.name() == "c",
  )
  assert_eq(heard_level(player), 64.0)
  // As does a waveform that is too long.
  let long = level_player([], frames=0)
  assert_true(
    raised(() => level_cue(long, "s(\"a\")", [("a", b'\x40')]).start())
    is Some(StartError::Sample(Refused(_, Limit(Length)))),
  )
}

///|
test "edits without a block between them use up nothing" {
  for paused in [true, false] {
    let player = level_player([], frames=256)
    level_cue(player, "s(\"own\")", [("own", b'\x40')]).start()
    assert_eq(heard_level(player), 64.0)
    if paused {
      player.pause()
    }
    for i in 0..<300 {
      let cue = level_cue(player, "s(\"own_\{i}\")", [("own_\{i}", b'\x20')])
      if paused {
        cue.replace()
        assert_eq(player.process(), None)
      } else {
        cue.start()
      }
    }
    // One for the cue that was heard, the one that plays and the one that came.
    assert_true(player.context.samples.scalar_capacity().0 <= 4 * 256)
  }
}

///|
test "a waveform that is refused takes no memory and no entry" {
  let player = level_player([], frames=128)
  let store = player.context.samples
  let load : (@palette.Sample) -> @moondsp.Pcm? raise = sample => {
    match sample.sound.name() {
      "long" => Some({ values: FixedArray::make(50000, 0.5), layout: Mono, })
      "odd" => Some({ values: FixedArray::make(3, 0.5), layout: Stereo, })
      "bad" => Some({ values: [0.0 / 0.0], layout: Mono, })
      _ => Some({ values: FixedArray::make(128, 0.5), layout: Mono, })
    }
  }
  let player = Player(player.context, player.sounds, samples=Loaded(load))
  level_cue(player, "s(\"a\")", [("a", b'\x40')]).start()
  assert_eq(heard_level(player), 64.0)
  for i in 0..<100 {
    for name in ["long", "odd", "bad"] {
      let good = "good_\{i}"
      let cue = level_cue(player, "s(\"[\{good},\{name}]\")", [
        (good, b'\x40'),
        (name, b'\x40'),
      ])
      assert_true(
        raised(() => cue.replace())
        is Some(ReplaceError::Sample(Refused(sample, _))) &&
        sample.sound.name() == name,
      )
    }
  }
  assert_eq(store.scalar_capacity().0, 128)
  level_cue(player, "s(\"[b,c]\")", [("b", b'\x40'), ("c", b'\x40')]).start()
  assert_eq(heard_level(player), 128.0)
}

///|
test "what the loader did to the player stays, even if the load fails" {
  let hook : Ref[() -> Unit raise] = Ref(() => ())
  let player = level_player([], during_load=() => (hook.val)())
  let other = level_cue(player, "s(\"b\")", [("b", b'\x20')])
  let cue = level_cue(player, "s(\"a\")", [("a", b'\x40')])
  hook.val = () => {
    hook.val = () => ()
    other.start()
    fail("offline")
  }
  assert_true(raised(() => cue.start()) is Some(StartError::PlaybackChanged))
  assert_eq(heard_level(player), 32.0)
}

///|
test "a note tells the rate of its own recording" {
  let rates = []
  let player = level_player([])
  player.observe_onsets(
    Some((_, onset) => {
      rates.push(onset.playback().slice().unwrap().rate.unwrap_or(0.0))
    }),
  )
  // In entry 0, whatever its number is in the catalog.
  level_cue(player, "note(\"c4\").s(\"b\").loopAt(1)", [
    ("a", b'\x20'),
    ("b", b'\x40'),
  ]).start()
  assert_eq(player.process(), None)
  // 4800 frames in a cycle of 96000.
  assert_eq(rates, [0.05])
}

///|
test "a score that takes the place of one that is over plays its own recordings" {
  let player = level_player([])
  let song = "song(section(\"a\",1/1000,s(\"a\")),part(\"p\",\"a\"))"
  level_cue(player, song, [("a", b'\x40')]).start()
  play_until(player, 1024L)
  assert_eq(player.state(), Ended)
  level_cue(player, "s(\"[a,b]\")", [("b", b'\x10'), ("a", b'\x20')]).replace()
  player.play()
  assert_eq(heard_level(player), 48.0)
}

///|
test "samples of the host are told apart by their names" {
  let base = level_player([])
  let load : (@palette.Sample) -> @moondsp.Pcm? raise = sample => {
    let level : Float = if sample.sound.name() == "a" { 0.5 } else { 0.25 }
    Some({ values: FixedArray::make(4800, level), layout: Mono, })
  }
  let player = Player(base.context, base.sounds, samples=Loaded(load))
  let catalog = @palette.Catalog::standard()
    .add_sample("a", root="C4")
    .add_sample("b", root="C4")
  player.compile(@mini.compile("s(\"[a,b]\")", catalog~)).start()
  assert_eq(heard_level(player), 96.0)
}

///|
test "a player with a loader needs a store" {
  let { context: { sample_rate, block_size, .. }, sounds, .. } = level_player([])
  let ctx = @moondsp.DspContext(sample_rate~, block_size~)
  let refused = raised(() => {
    ignore(Player(ctx, sounds, samples=Loaded(_ => None)))
  })
  assert_true(refused is Some(SetupError::NoSampleStore))
  assert_true("\{refused.unwrap()}".contains("sample_store()"))
  ignore(Player(ctx, sounds))
}

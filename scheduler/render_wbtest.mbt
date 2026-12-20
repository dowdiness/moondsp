///|
test "Unrepresentable render frame silences dry and send without accepting queued edits" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    p.constant(1.0)
  })
  let pool = @moondsp.VoicePool(patch, ctx, max_voices=1, gate_key=Gate)
  let pools = VoicePools()
  let only = pools.add(pool)
  let tempo = @transport.Tempo(1000.0)
  let route = (_ : @sound.Sound) => only
  let sched = OfflineRenderer(tempo~, ctx~, pools~, route~)
  let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch=60.0)
  let snapshot = @pattern.PatternDoc::atom(
    id=@identity.PatternNodeId::from_string("unaccepted"),
    value=@score.ScoreEvent(sound),
    content=sound.content(),
  ).lower()
  sched.queue(snapshot)
  // Move directly to the last representable sample at 1000 BPM without
  // rendering billions of blocks. The next 128-sample frame overflows ticks.
  let mut remaining = 1152921504606L
  while remaining > 0L {
    let count = if remaining > 2147483647L {
      2147483647
    } else {
      remaining.to_int()
    }
    assert_true(sched.clock.advance(count.reinterpret_as_uint()) is Completed)
    remaining -= count.to_int64()
  }
  let before = sched.sample_counter()
  let output = @moondsp.StereoBuffer::filled(128)
  output.left().fill(1.0)
  output.right().fill(-1.0)
  let reverb_send = @moondsp.StereoBuffer::filled(128)
  reverb_send.left().fill(2.0)
  reverb_send.right().fill(-2.0)
  let left = output.left()
  let right = output.right()
  let send_left = reverb_send.left()
  let send_right = reverb_send.right()
  assert_true(
    sched.render(output=output.mut_view(), reverb_send=reverb_send.mut_view())
    is Exhausted,
  )
  for buffer in [left, right, send_left, send_right] {
    for i in 0..<buffer.length() {
      assert_eq(buffer.get(i), 0.0)
    }
  }
  assert_eq(sched.sample_counter(), before)
  assert_eq(sched.active_note_count(), 0)
}

///|
#derive(Debug)
priv struct RenderFastBpm(Int32)

///|
impl @cqc.Arbitrary for RenderFastBpm with fn arbitrary(size, rs) {
  RenderFastBpm(@cqc.int_range(500, 1000, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for RenderFastBpm with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 500)
  .filter(d => d >= 0)
  .map(d => RenderFastBpm(500 + d))
}

///|
#derive(Debug)
priv struct RenderShortDen(Int32)

///|
impl @cqc.Arbitrary for RenderShortDen with fn arbitrary(size, rs) {
  RenderShortDen(@cqc.int_range(50, 199, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for RenderShortDen with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 50)
  .filter(d => d >= 0)
  .map(d => RenderShortDen(50 + d))
}

///|
#derive(Debug)
priv struct RenderExtraBlocks(Int32)

///|
impl @cqc.Arbitrary for RenderExtraBlocks with fn arbitrary(size, rs) {
  RenderExtraBlocks(@cqc.int_range(2, 11, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for RenderExtraBlocks with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2)
  .filter(d => d >= 0)
  .map(d => RenderExtraBlocks(2 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct FiniteRenderCase {
  bpm : RenderFastBpm
  den : RenderShortDen
  extra_blocks : RenderExtraBlocks
}

///|
test "Finite song stops advancing clock after end and active notes finish" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=128,
  )
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    p.constant(1.0)
  })
  let output = @moondsp.StereoBuffer::filled(128, init=0.0)
  let reverb_send = @moondsp.StereoBuffer::filled(128, init=0.0)
  @cqc.check(
    (c : FiniteRenderCase) => {
      let pool = @moondsp.VoicePool(patch, ctx, max_voices=1, gate_key=Gate)
      let pools = VoicePools()
      let only = pools.add(pool)
      let tempo = @transport.Tempo(c.bpm.0.to_double())
      let route = (_ : @sound.Sound) => only
      let sched = OfflineRenderer(tempo~, ctx~, pools~, route~)
      let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch=60.0)
      let snapshot = @pattern.PatternDoc::atom(
        id=@identity.PatternNodeId::from_string("finite:note"),
        value=@score.ScoreEvent(sound),
        content=sound.content(),
      ).lower()
      let section = @song.Section(
        id=@identity.SectionId::from_string("finite:sec"),
        length_cycles=@time.Rational(1L, c.den.0.to_int64()),
        layers=[
          @song.SectionLayer(
            id=@identity.SectionLayerId::from_string("finite:layer"),
            content=snapshot,
          ),
        ],
      )
      let song = @song.Song(parts=[
        @song.SongPart::at(
          id=@identity.OccurrenceId::from_string("finite:part"),
          start=@time.Rational(0L, 1L),
          section~,
        ),
      ])
      sched.replace(song)
      for _ in 0..<200 {
        assert_true(
          sched.render(
            output=output.mut_view(),
            reverb_send=reverb_send.mut_view(),
          )
          is Completed,
        )
        if sched.song_end() is Reached(_, _) && sched.active_note_count() == 0 {
          break
        }
      }
      assert_true(sched.song_end() is Reached(_, _))
      assert_eq(sched.active_note_count(), 0)
      let frozen_sample = sched.sample_counter()
      for _ in 0..<c.extra_blocks.0 {
        assert_true(
          sched.render(
            output=output.mut_view(),
            reverb_send=reverb_send.mut_view(),
          )
          is Completed,
        )
        assert_eq(sched.sample_counter(), frozen_sample)
      }
      let mut remaining = 1152921504606L - sched.sample_counter()
      while remaining > 0L {
        let count = if remaining > 2147483647L {
          2147483647
        } else {
          remaining.to_int()
        }
        assert_true(
          sched.clock.advance(count.reinterpret_as_uint()) is Completed,
        )
        remaining -= count.to_int64()
      }
      let at_limit = sched.sample_counter()
      assert_true(
        sched.render(
          output=output.mut_view(),
          reverb_send=reverb_send.mut_view(),
        )
        is Completed,
      )
      assert_eq(sched.sample_counter(), at_limit)
      true
    },
    observe=c => {
      [
        @cqc.classify(c.bpm.0 >= 800, "high bpm >= 800"),
        @cqc.classify(c.den.0 >= 120, "short section den >= 120"),
      ]
    },
    count=10,
  )
}

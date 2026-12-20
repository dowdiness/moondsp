///|
/// 48 kHz, 128-sample blocks, 120 BPM: one cycle lasts two seconds.
const BUS_RATE : Double = 48000.0

///|
const BUS_SECONDS_PER_CYCLE : Double = 2.0

///|
const BUS_BLOCK : Int32 = 128

///|
fn bus_id(name : String) -> @identity.PatternNodeId {
  @identity.PatternNodeId::from_string("bus-follow:" + name) catch {
    _ => abort("bad id")
  }
}

///|
/// One note held for 2 cycles under `slow(2)`, with `lpf` read from `cutoff`
/// over the first cycle before the stretch.
fn bus_doc(
  cutoff : (Double) -> Double,
) -> @pattern.PatternSnapshot[@score.ScoreEvent, Unit] raise {
  @pattern.PatternDoc::merge_control(
    id=bus_id("merge"),
    left=@pattern.PatternDoc::atom(
      id=bus_id("note"),
      value=played(@pattern.ControlMap::single(Note, 60.0)),
    ),
    right=@pattern.PatternDoc::continuous(
      id=bus_id("lpf"),
      key=LowpassCutoff,
      f=t => cutoff(t.to_double()),
      signature="cutoff",
    ),
  )
  .slow(id=bus_id("slow"), factor=scale(2))
  .lower()
}

///|
fn bus_pool(
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool[@control.Control] raise {
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    let lpf = p
      .oscillator(p.constant(110.0), waveform=Saw)
      .biquad(
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=p.bind(LowpassCutoff, default=8000.0),
        q=0.707,
      )
    let env = p.adsr(
      attack=0.005,
      decay=0.01,
      sustain=1.0,
      release=0.05,
      gate=p.gate(Gate),
    )
    lpf.shaped_by(env, level=1.0)
  })
  @moondsp.VoicePool(patch, ctx, max_voices=4, gate_key=Gate)
}

///|
/// Per-block brightness (RMS of the first difference, which rises with the
/// lowpass cutoff) of two cycles played through the scheduler.
fn bus_brightness(
  snapshot : @pattern.PatternSnapshot[@score.ScoreEvent, Unit],
) -> Array[Double] raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BUS_RATE),
    block_size=BUS_BLOCK,
  )
  let scheduler = scheduler_on(bus_pool(ctx), ctx)
  scheduler.queue(snapshot)
  let output = @moondsp.StereoBuffer::filled(BUS_BLOCK)
  let left = output.left()
  let mut previous = 0.0
  [
    for _ in 0..<((2.0 * BUS_SECONDS_PER_CYCLE * BUS_RATE).to_int() / BUS_BLOCK) => {
      assert_true(scheduler.render(output=output.mut_view()) is Completed)
      let mut slope = 0.0
      for i in 0..<BUS_BLOCK {
        let step = left.get(i) - Float::from_double(previous)
        slope += step.to_double() * step.to_double()
        previous = left.get(i).to_double()
      }
      (slope / BUS_BLOCK.to_double()).sqrt()
    }
  ]
}

///|
/// Brightness over the 0.06 s (22 blocks, about 6.6 saw periods) ending at
/// cycle position `cycle`, scaled by 1000.
fn bus_brightness_at(blocks : Array[Double], cycle : Double) -> Double {
  let seconds = cycle * BUS_SECONDS_PER_CYCLE
  let end_ = (seconds * BUS_RATE / BUS_BLOCK.to_double()).to_int()
  let mut energy = 0.0
  for index in (end_ - 22)..<end_ {
    energy += blocks[index] * blocks[index]
  }
  ((energy / 22.0).sqrt() * 100000.0).round() / 100.0
}

///|
test "a held voice follows a stretched lpf sweep through its bus" {
  let times = [0.25, 0.5, 1.0, 1.5, 1.99]
  let swept = bus_brightness(bus_doc(t => 200.0 + 3800.0 * t))
  // A voice fixed at the sweep's current cutoff: 200 + 1900 * t after slow(2).
  let reference = times.map(t => {
    let cutoff = 200.0 + 1900.0 * t
    bus_brightness_at(bus_brightness(bus_doc(_ => cutoff)), t)
  })
  let unfollowed = bus_brightness(bus_doc(_ => 200.0))
  let row = (values : Array[Double]) => values.map(v => v.to_string()).join(" ")
  inspect(
    [
      "swept     " + row(times.map(t => bus_brightness_at(swept, t))),
      "reference " + row(reference),
      "constant  " + row(times.map(t => bus_brightness_at(unfollowed, t))),
    ].join("\n"),
    content=(
      #|swept     10.85 14.52 19.88 23.99 27.37
      #|reference 11.13 14.73 20.03 24.12 27.47
      #|constant  5.53 5.52 5.52 5.52 5.53
    ),
  )
}

///|
/// RMS of the first block of `doc` played with gain bound to the voice frame.
fn bus_first_block_rms(
  doc : @pattern.PatternDoc[@score.ScoreEvent],
) -> Double raise {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BUS_RATE),
    block_size=BUS_BLOCK,
  )
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    p.oscillator(p.constant(110.0), waveform=Saw)
  })
  let pool = @moondsp.VoicePool(
    patch,
    ctx,
    max_voices=4,
    gate_key=Gate,
    mix=@moondsp.VoiceMixKeys(gain=Gain),
  )
  let scheduler = scheduler_on(pool, ctx)
  scheduler.queue(doc.lower())
  let output = @moondsp.StereoBuffer::filled(BUS_BLOCK)
  let left = output.left()
  assert_true(scheduler.render(output=output.mut_view()) is Completed)
  let mut energy = 0.0
  for i in 0..<BUS_BLOCK {
    energy += left.get(i).to_double() * left.get(i).to_double()
  }
  (energy / BUS_BLOCK.to_double()).sqrt()
}

///|
#derive(Debug)
priv struct LowBusGain(Double)

///|
impl @cqc.Arbitrary for LowBusGain with fn arbitrary(size, rs) {
  LowBusGain(
    @cqc.int_range(1, 3, inclusive=true)
    .map(lo => lo.to_double() * 0.1)
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for LowBusGain with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 0.1)
  .filter(d => d >= 0.0)
  .map(d => LowBusGain(0.1 + d))
}

///|
#derive(Debug)
priv struct HighBusGain(Double)

///|
impl @cqc.Arbitrary for HighBusGain with fn arbitrary(size, rs) {
  HighBusGain(
    @cqc.int_range(5, 9, inclusive=true)
    .map(hi => hi.to_double() * 0.1)
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for HighBusGain with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 0.5)
  .filter(d => d >= 0.0)
  .map(d => HighBusGain(0.5 + d))
}

///|
#derive(Debug)
priv struct BusMidiPitch(Double)

///|
impl @cqc.Arbitrary for BusMidiPitch with fn arbitrary(size, rs) {
  BusMidiPitch(
    @cqc.int_range(48, 83, inclusive=true).map(p => p.to_double()).run(size, rs),
  )
}

///|
impl @cqc.Shrink for BusMidiPitch with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 48.0)
  .filter(d => d >= 0.0)
  .map(d => BusMidiPitch(48.0 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct RevBusGainCase {
  low_gain : LowBusGain
  high_gain : HighBusGain
  pitch : BusMidiPitch
}

///|
test "a voice starts from its bus value, which rev defines" {
  // Reversed, the second slot's note sounds first. Its bus reads the step
  // just before the slot's end (high); the slot's own query samples its
  // start (low).
  @cqc.check(
    (c : RevBusGainCase) => {
      let low_gain = c.low_gain.0
      let high_gain = c.high_gain.0
      let pitch = c.pitch.0
      let doc = (gain : @pattern.PatternDoc[@pattern.ControlMap]) => {
        @pattern.PatternDoc::sequence(id=bus_id("seq"), docs=[
          @pattern.PatternDoc::atom(
            id=bus_id("other"),
            value=played(@pattern.ControlMap::single(Gain, 0.0)),
          ),
          @pattern.PatternDoc::merge_control(
            id=bus_id("merge"),
            left=@pattern.PatternDoc::atom(
              id=bus_id("note"),
              value=played(@pattern.ControlMap::single(Note, pitch)),
            ),
            right=gain,
          ),
        ]).rev(id=bus_id("rev"))
      }
      let steps = bus_first_block_rms(
        doc(
          @pattern.PatternDoc::sequence(id=bus_id("steps"), docs=[
            @pattern.PatternDoc::pure(
              id=bus_id("low"),
              value=@pattern.ControlMap::single(Gain, low_gain),
            ),
            @pattern.PatternDoc::pure(
              id=bus_id("high"),
              value=@pattern.ControlMap::single(Gain, high_gain),
            ),
          ]),
        ),
      )
      let fixed = bus_first_block_rms(
        doc(
          @pattern.PatternDoc::pure(
            id=bus_id("fixed"),
            value=@pattern.ControlMap::single(Gain, high_gain),
          ),
        ),
      )
      assert_true(fixed > 0.0)
      assert_true((steps / fixed - 1.0).abs() < 0.01)
      true
    },
    count=25,
  )
}

///|
test "the scheduler reports the value each held voice follows, at every block start, on its material clock" {
  let source = @identity.SourceAtomId::SourceAtomId(
    @identity.SourceEpoch::SourceEpoch(3L),
    7L,
  )
  let snapshot = @pattern.PatternDoc::merge_control(
      id=bus_id("merge"),
      // Two chord tones follow one signal.
      left=@pattern.PatternDoc::stack(id=bus_id("chord"), docs=[
        @pattern.PatternDoc::atom(
          id=bus_id("root"),
          value=played(@pattern.ControlMap::single(Note, 60.0)),
        ),
        @pattern.PatternDoc::atom(
          id=bus_id("third"),
          value=played(@pattern.ControlMap::single(Note, 64.0)),
        ),
      ]),
      right=@pattern.PatternDoc::continuous(
        id=bus_id("lpf"),
        key=LowpassCutoff,
        f=t => 200.0 + 3800.0 * t.to_double(),
        signature="sweep",
        source=Some(source),
      ),
    )
    .slow(id=bus_id("slow"), factor=scale(2))
    .lower()
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BUS_RATE),
    block_size=BUS_BLOCK,
  )
  let scheduler = scheduler_on(bus_pool(ctx), ctx, bpm=240.0)
  let observer = RecordingObserver::attached(scheduler)
  scheduler.queue(snapshot)
  let output = @moondsp.StereoBuffer::filled(BUS_BLOCK)
  // Block 375 starts at sample 48000: one cycle, halfway through the stretched sweep.
  for _ in 0..<376 {
    assert_true(scheduler.render(output=output.mut_view()) is Completed)
  }
  // Block 375 reports sample 48000: signal 3/7 at material cycle 1, value
  // 2100, once for each chord tone.
  let signals = observer.signals
  @debug.assert_eq(signals[signals.length() - 2:].to_owned(), [
    (48000L, 3L, 7L, 1.0, 2100.0),
    (48000L, 3L, 7L, 1.0, 2100.0),
  ])
  // The chord started in block 0, so blocks 1 to 375 report both tones.
  @debug.assert_eq(signals.length(), 2 * 375)
  for index in 1..<375 {
    assert_eq(signals[2 * index].0 - signals[2 * index - 2].0, 128L)
  }
}

///|
test "the scheduler keeps reporting through a voice's release and stops once it is idle" {
  let snapshot = @pattern.PatternDoc::merge_control(
    id=bus_id("merge"),
    // The note sounds for the first half of the cycle.
    left=@pattern.PatternDoc::sequence(id=bus_id("seq"), docs=[
      @pattern.PatternDoc::atom(
        id=bus_id("note"),
        value=played(@pattern.ControlMap::single(Note, 60.0)),
      ),
      @pattern.PatternDoc::silence(id=bus_id("rest")),
    ]),
    right=@pattern.PatternDoc::continuous(
      id=bus_id("lpf"),
      key=LowpassCutoff,
      f=t => 200.0 + 3800.0 * t.to_double(),
      signature="sweep",
      source=Some(
        @identity.SourceAtomId::SourceAtomId(
          @identity.SourceEpoch::SourceEpoch(3L),
          7L,
        ),
      ),
    ),
  ).lower()
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BUS_RATE),
    block_size=BUS_BLOCK,
  )
  let scheduler = scheduler_on(bus_pool(ctx), ctx, bpm=240.0)
  let observer = RecordingObserver::attached(scheduler)
  scheduler.queue(snapshot)
  let output = @moondsp.StereoBuffer::filled(BUS_BLOCK)
  // The cycle is 48000 samples: the gate closes at sample 24000, the 50 ms
  // release ends 2400 samples later, and the next note starts at 48000.
  for _ in 0..<300 {
    assert_true(scheduler.render(output=output.mut_view()) is Completed)
  }
  let last = observer.signals[observer.signals.length() - 1].0
  assert_true(last > 24000L && last < 24000L + 2400L + 2L * 128L)
  let count = observer.signals.length()
  for _ in 0..<50 {
    assert_true(scheduler.render(output=output.mut_view()) is Completed)
  }
  assert_eq(observer.signals.length(), count)
}

///|
test "the scheduler keeps signals of different epochs apart even when their serials match" {
  let voice = (name : String, epoch : Int64, note : Double) => {
    @pattern.PatternDoc::merge_control(
      id=bus_id("merge-\{name}"),
      left=@pattern.PatternDoc::atom(
        id=bus_id("note-\{name}"),
        value=played(@pattern.ControlMap::single(Note, note)),
      ),
      right=@pattern.PatternDoc::continuous(
        id=bus_id("lpf-\{name}"),
        key=LowpassCutoff,
        f=t => 200.0 + 3800.0 * t.to_double(),
        signature="sweep",
        source=Some(
          @identity.SourceAtomId::SourceAtomId(
            @identity.SourceEpoch::SourceEpoch(epoch),
            7L,
          ),
        ),
      ),
    )
  }
  let snapshot = @pattern.PatternDoc::stack(id=bus_id("both"), docs=[
    voice("old", 3L, 60.0),
    voice("new", 4L, 64.0),
  ]).lower()
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BUS_RATE),
    block_size=BUS_BLOCK,
  )
  let scheduler = scheduler_on(bus_pool(ctx), ctx, bpm=240.0)
  let observer = RecordingObserver::attached(scheduler)
  scheduler.queue(snapshot)
  let output = @moondsp.StereoBuffer::filled(BUS_BLOCK)
  for _ in 0..<11 {
    assert_true(scheduler.render(output=output.mut_view()) is Completed)
  }
  // Blocks 1 to 10 each give one report per epoch.
  let epochs = observer.signals.map(signal => signal.1)
  assert_eq(epochs.length(), 20)
  @debug.assert_eq(epochs.filter(epoch => epoch == 3L).length(), 10)
  @debug.assert_eq(epochs.filter(epoch => epoch == 4L).length(), 10)
}

///|
/// Everything a scheduler reports, in order: onsets as their sample and
/// pitch (none for a drum hit), signal values as `(sample, epoch, serial,
/// material, value)`.
struct RecordingObserver {
  onsets : Array[(Int64, Double?)]
  signals : Array[(Int64, Int64, Int64, Double, Double)]
}

///|
/// An observer of `scheduler`'s onsets and signal values.
fn RecordingObserver::attached(
  scheduler : @scheduler.OfflineRenderer,
) -> RecordingObserver {
  let observer = { onsets: [], signals: [], }
  scheduler.observe_onsets(
    Some((sample, source) => {
      let pitch = match source.event().value.sound {
        Note(_, pitch~) | Play(_, pitch~) => Some(pitch)
        Hit(_) => None
      }
      observer.onsets.push((sample, pitch))
    }),
  )
  scheduler.observe_signals(
    Some((sample, signal, material, value) => {
      observer.signals.push(
        (sample, signal.epoch().serial(), signal.serial(), material, value),
      )
    }),
  )
  observer
}

///|
test "an unrepresentable follow sample fails the offline block and clears voices" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(BUS_RATE),
    block_size=BUS_BLOCK,
  )
  let pool = bus_pool(ctx)
  let renderer = scheduler_on(pool, ctx)
  let output = ctx.make_stereo_buffer()
  // At zero the control is well defined. At the next block boundary its
  // reduced denominator cannot fit. The note's own clock still fits.
  let signal = @pattern.PatternDoc::continuous(
    id=bus_id("precise"),
    key=LowpassCutoff,
    f=t => 440.0 + t.to_double(),
    signature="precise",
  )
  let doc = @pattern.PatternDoc::merge_control(
    id=bus_id("merge-precise"),
    left=@pattern.PatternDoc::atom(
      id=bus_id("held"),
      value=played(@pattern.ControlMap::single(Note, 60.0)),
    ),
    right=signal.fast(
      id=bus_id("precise-rate"),
      factor=@pattern.TimeScale(
        @time.Rational(9223372036854775806L, 9223372036854775807L),
      ),
    ),
  )
  renderer.replace(doc.lower())
  assert_true(renderer.render(output=output.mut_view()) is Completed)
  assert_eq(renderer.active_note_count(), 1)
  assert_true(pool.has_followers())
  let result = Ok(renderer.render(output=output.mut_view())) catch {
    e => Err(e)
  }
  assert_true(result is Err(TimeOverflow))
  assert_eq(renderer.sample_counter(), BUS_BLOCK.to_int64())
  assert_false(pool.has_followers())
  assert_eq(renderer.active_note_count(), 0)
  for i in 0..<BUS_BLOCK {
    assert_eq(output.left().get(i), 0.0)
    assert_eq(output.right().get(i), 0.0)
  }
}

///|
fn rendered(block : Int32, samples : Int32) -> Array[Double] raise {
  let sample_rate = @dsp.SampleRate(48000.0)
  let context = @dsp.DspContext(sample_rate~, block_size=block)
  let hit = @step_hits.Hit(220.0, decay_seconds=0.02, sample_rate~)
  let steps = [ for i in 0..<16 => if i % 4 == 0 { Some(hit) } else { None } ]
  let hits = @step_hits.StepHits(
    @transport.Steps::over(steps[:], cycles=1),
    @meter.Tempo(120.0),
    context~,
  )
  hits.start()
  let output = context.make_buffer()
  let pcm : Array[Double] = []
  while pcm.length() < samples {
    assert_true(hits.render_block(output))
    for i in 0..<block {
      pcm.push(output.get(i).to_double())
    }
  }
  pcm[:samples].to_owned()
}

///|
test "prop: hits sound from their onsets, the same under every block size" {
  let reference = rendered(1, 30000)
  for onset in [0, 24000] {
    assert_eq(reference[onset], 0.0)
    assert_true(reference[onset + 1] > 0.0)
  }
  assert_eq(reference[23999], 0.0)
  @qc.quick_check_fn_error((block : UInt32) => {
    let block = if block % 2U == 0U {
      [64, 128, 256, 100][(block / 2U % 4U).reinterpret_as_int()]
    } else {
      (block % 4096U).reinterpret_as_int() + 1
    }
    assert_true(rendered(block, 30000) == reference)
    true
  })
}

///|
/// 48 kHz and 120 BPM: a step is 6000 samples and a bar 96000.
const BAR : Int32 = 96000

///|
/// The low and high hits of the scenarios below.
fn kit() -> (@step_hits.Hit, @step_hits.Hit) raise {
  let sample_rate = @dsp.SampleRate(48000.0)
  (
    @step_hits.Hit(110.0, decay_seconds=0.2, sample_rate~),
    @step_hits.Hit(880.0, decay_seconds=0.02, sample_rate~),
  )
}

///|
test "a fill and the main pattern both survive a stop and restart" {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let (low, high) = kit()
  let rate = @transport.StepRate(steps=16)
  let beat = @transport.Steps([Some(low), None, None], rate)
  let hits = @step_hits.StepHits(beat, @meter.Tempo(120.0), context~)
  let fill = hits.cue(@transport.Steps([Some(high), None], rate))
  let output = context.make_buffer()
  let first_block = () => {
    hits.start()
    assert_true(hits.render_block(output))
    hits.stop()
    [
      for i in 0..<128 => output.get(i)
    ]
  }
  let main = first_block()
  fill.play()
  let accent = first_block()
  assert_true(accent[1] > main[1])
  hits.main.play()
  assert_eq(first_block(), main)
}

///|
/// Steps from a grid of `L` (low), `H` (high) and `.` (rest).
fn grid(text : String) -> Array[@step_hits.Hit?] raise {
  let (low, high) = kit()
  [
    for char in text => {
      match char {
        'L' => Some(low)
        'H' => Some(high)
        _ => None
      }
    }
  ]
}

///|
/// Renders `samples` of `steps` in blocks of `block`, making each of `edits`,
/// given the demo and the steps it was made with, before the block that
/// starts at its sample.
fn played_hits(
  block : Int32,
  samples : Int32,
  steps : Array[@step_hits.Hit?],
  edits~ : Array[
    (
      Int32,
      (@step_hits.StepHits, @transport.Steps[@step_hits.Hit]) -> Unit raise,
    ),
  ] = [],
) -> Array[Double] raise {
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=block,
  )
  let steps = @transport.Steps::over(steps[:], cycles=1)
  let hits = @step_hits.StepHits(steps, @meter.Tempo(120.0), context~)
  hits.start()
  let output = context.make_buffer()
  let pcm : Array[Double] = []
  while pcm.length() < samples {
    for edit in edits {
      if edit.0 == pcm.length() {
        (edit.1)(hits, steps)
      }
    }
    assert_true(hits.render_block(output))
    for i in 0..<block {
      pcm.push(output.get(i).to_double())
    }
  }
  pcm[:samples].to_owned()
}

///|
/// The four-on-the-floor groove of the scenarios: low on the beats, high
/// between them.
const GROOVE : String = "L.H.L.H.L.H.L.H."

///|
/// An edit at sample 30720, between steps 5 and 6, and one at 49152, between
/// steps 8 and 9. Both are whole blocks of 64, 128 and 256 frames.
const EARLY : Int32 = 30720

///|
const LATE : Int32 = 49152

///|
fn same(
  a : Array[Double],
  b : Array[Double],
  from : Int32,
  until : Int32,
) -> Bool {
  a[from:until] == b[from:until]
}

///|
test "a rest edited into a hit before its step plays as if it had always been a hit" {
  let (_, high) = kit()
  for block in [64, 128, 256] {
    let edited = played_hits(block, 2 * BAR, grid(GROOVE), edits=[
      (EARLY, (_, steps) => steps[7] = Some(high)),
    ])
    assert_true(edited == played_hits(block, 2 * BAR, grid("L.H.L.HHL.H.L.H.")))
  }
}

///|
test "a hit already played, edited, changes from its next bar on" {
  let (_, high) = kit()
  for block in [64, 128, 256] {
    let edited = played_hits(block, 2 * BAR, grid(GROOVE), edits=[
      (EARLY, (_, steps) => steps[0] = Some(high)),
    ])
    let before = played_hits(block, 2 * BAR, grid(GROOVE))
    let after = played_hits(block, 2 * BAR, grid("H.H.L.H.L.H.L.H."))
    assert_true(same(edited, before, 0, BAR))
    // From the last common strike, step 14 at 84000, both play the same.
    assert_true(same(edited, after, 84000, 2 * BAR))
    assert_true(!same(edited, after, 0, BAR))
  }
}

///|
test "a whole pattern replaced mid-bar plays from the next step, keeping the bar" {
  for block in [64, 128, 256] {
    let replaced = played_hits(block, 2 * BAR, grid(GROOVE), edits=[
      (
        LATE,
        (hits, _) => {
          hits
          .cue(@transport.Steps::over(grid("H.LH..L.HH.LH..L")[:], cycles=1))
          .play()
        },
      ),
    ])
    let before = played_hits(block, 2 * BAR, grid(GROOVE))
    let after = played_hits(block, 2 * BAR, grid("H.LH..L.HH.LH..L"))
    assert_true(same(replaced, before, 0, 54000))
    // Step 9 at 54000 is the new pattern's first strike after the edit.
    assert_true(same(replaced, after, 54000, 2 * BAR))
  }
}

///|
test "a tempo change keeps the position: the next step lands where the rest of its distance takes it" {
  let reference = played_hits(1, BAR, grid(GROOVE), edits=[
    (LATE, (hits, _) => hits.set_tempo(@meter.Tempo(150.0))),
  ])
  // At 49152 the bar is 49152 / 96000 through; step 10 is 10 / 16 through,
  // 0.1130 bars on, which at 150 BPM (76800 samples a bar) is 8678.4
  // samples: the first sample at or after it is 57831.
  assert_eq(reference[57831], 0.0)
  assert_true(reference[57832] > 0.0)
  for block in [64, 128, 256] {
    assert_true(
      played_hits(block, BAR, grid(GROOVE), edits=[
        (LATE, (hits, _) => hits.set_tempo(@meter.Tempo(150.0))),
      ]) ==
      reference,
    )
  }
}

///|
/// `grid` with each hit named instead.
fn names(text : String) -> Array[String?] {
  [
    for char in text => {
      match char {
        'L' => Some("low")
        'H' => Some("high")
        _ => None
      }
    }
  ]
}

///|
/// The onsets of one bar and a half of `text`, as `sample:name`, with each of
/// `edits` made before the 256-frame block that starts at its sample.
fn onsets(
  text : String,
  edits~ : Array[
    (
      Int32,
      (@transport.Clock, @transport.Track[String], @transport.Steps[String]) -> Unit raise,
    ),
  ] = [],
) -> String raise {
  let steps = @transport.Steps::over(names(text)[:], cycles=1)
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let track = @transport.Track(steps, clock)
  clock.start()
  let frames = @meter.BlockFrames(256)
  let played = []
  for sample = 0; sample < BAR + BAR / 2; sample = sample + 256 {
    for edit in edits {
      if edit.0 == sample {
        (edit.1)(clock, track, steps)
      }
    }
    guard clock.next_block(frames) is Some(block) else {
      fail("expected block")
    }
    while track.next_hit(block) is Some({ offset, payload: Some(name), .. }) {
      played.push("\{sample + offset}:\{name}")
    }
  }
  played.join(" ")
}

///|
test "the onsets of the fixed groove and of each edit" {
  inspect(
    onsets(GROOVE),
    content=(
      #|0:low 12000:high 24000:low 36000:high 48000:low 60000:high 72000:low 84000:high 96000:low 108000:high 120000:low 132000:high 144000:low
    ),
  )
  inspect(
    onsets(GROOVE, edits=[(EARLY, (_, _, steps) => steps[7] = Some("high"))]),
    content=(
      #|0:low 12000:high 24000:low 36000:high 42000:high 48000:low 60000:high 72000:low 84000:high 96000:low 108000:high 120000:low 132000:high 138000:high 144000:low
    ),
  )
  inspect(
    onsets(GROOVE, edits=[(EARLY, (_, _, steps) => steps[0] = Some("high"))]),
    content=(
      #|0:low 12000:high 24000:low 36000:high 48000:low 60000:high 72000:low 84000:high 96000:high 108000:high 120000:low 132000:high 144000:low
    ),
  )
  inspect(
    onsets(GROOVE, edits=[
      (
        LATE,
        (_, track, _) => {
          track
          .cue(@transport.Steps::over(names("H.LH..L.HH.LH..L")[:], cycles=1))
          .play()
        },
      ),
    ]),
    content=(
      #|0:low 12000:high 24000:low 36000:high 48000:low 54000:high 66000:low 72000:high 90000:low 96000:high 108000:low 114000:high 132000:low 144000:high
    ),
  )
  inspect(
    onsets(GROOVE, edits=[
      (LATE, (clock, _, _) => clock.set_tempo(@meter.Tempo(150.0))),
    ]),
    content=(
      #|0:low 12000:high 24000:low 36000:high 48000:low 57831:high 67431:low 77031:high 86631:low 96231:high 105831:low 115431:high 125031:low 134631:high
    ),
  )
}

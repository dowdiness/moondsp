///|
/// Renders `samples` samples of four-on-the-floor hits in blocks of `block`.
fn rendered(block : Int32, samples : Int32) -> Array[Double] raise {
  let sample_rate = @dsp.SampleRate(48000.0)
  let context = @dsp.DspContext(sample_rate~, block_size=block)
  let hit = @step_hits.Hit::Hit(220.0, decay_seconds=0.02, sample_rate~)
  let steps = [ for i in 0..<16 => if i % 4 == 0 { Some(hit) } else { None } ]
  let hits = @step_hits.StepHits::StepHits(
    steps,
    @transport.Tempo(120.0),
    context~,
  )
  hits.start()
  let output = context.make_buffer()
  let pcm = []
  while pcm.length() < samples {
    assert_true(hits.render_block(output) is None)
    for i in 0..<block {
      pcm.push(output.get(i))
    }
  }
  pcm
}

///|
test "hits sound from their onsets, the same under every block partition" {
  let reference = rendered(128, 100000)
  for block in [64, 256, 100, 6000] {
    let pcm = rendered(block, 100000)
    assert_true(pcm[:100000] == reference[:100000])
  }
  // Each hit restarts the sine at phase 0, so it is audible from the sample
  // after its onset and has decayed to silence well before the next one.
  for onset in [0, 24000, 48000, 72000, 96000] {
    assert_eq(reference[onset], 0.0)
    assert_true(reference[onset + 1] > 0.0)
    assert_eq(reference[onset - 1 + (if onset == 0 { 1 } else { 0 })], 0.0)
  }
}

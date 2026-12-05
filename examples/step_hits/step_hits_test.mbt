///|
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

///|
const REVERB_BENCH_SAMPLE_RATE : Double = 48000.0

///|
const REVERB_BENCH_BLOCK_SIZE : Int32 = 128

///|
test "bench/reverb/dry_stereo_copy_128" (b : @bench.T) {
  let context = DspContext(
    sample_rate=SampleRate(REVERB_BENCH_SAMPLE_RATE),
    block_size=REVERB_BENCH_BLOCK_SIZE,
  )
  let left_input = context.make_buffer()
  let right_input = context.make_buffer()
  let left_output = context.make_buffer()
  let right_output = context.make_buffer()
  for i in 0..<REVERB_BENCH_BLOCK_SIZE {
    left_input.set(i, Float::from_int(i % 17 - 8) * 0.01)
    right_input.set(i, Float::from_int(i % 13 - 6) * 0.01)
  }
  b.bench(fn() {
    for i in 0..<REVERB_BENCH_BLOCK_SIZE {
      left_output.set(i, left_input.get(i))
      right_output.set(i, right_input.get(i))
    }
    b.keep(left_output)
    b.keep(right_output)
  })
}

///|
test "bench/reverb/shared_stereo_128" (b : @bench.T) {
  let context = DspContext(
    sample_rate=SampleRate(REVERB_BENCH_SAMPLE_RATE),
    block_size=REVERB_BENCH_BLOCK_SIZE,
  )
  let reverb = StereoReverb(SampleRate(REVERB_BENCH_SAMPLE_RATE))
  let input = context.make_stereo_buffer()
  let output = context.make_stereo_buffer()
  for i in 0..<REVERB_BENCH_BLOCK_SIZE {
    input.left.set(i, Float::from_int(i % 17 - 8) * 0.01)
    input.right.set(i, Float::from_int(i % 13 - 6) * 0.01)
  }
  b.bench(fn() {
    reverb.process(input=input.view(), output=output.mut_view())
    b.keep(output)
  })
}

///|
test "bench/reverb/mono_128" (b : @bench.T) {
  let reverb = MonoReverb(SampleRate(REVERB_BENCH_SAMPLE_RATE))
  let input = AudioBuffer::filled(REVERB_BENCH_BLOCK_SIZE)
  for i in 0..<REVERB_BENCH_BLOCK_SIZE {
    input.set(i, Float::from_int(i % 17 - 8) * 0.01)
  }
  let block = AudioBuffer::filled(REVERB_BENCH_BLOCK_SIZE)
  b.bench(fn() {
    for i in 0..<REVERB_BENCH_BLOCK_SIZE {
      block.set(i, input.get(i))
    }
    reverb.process_in_place(block.mut_view())
    b.keep(block)
  })
}

///|
test "copy_buffer: source shorter than target zero-fills remainder" {
  let src = AudioBuffer::filled(2, init=0.8)
  let tgt = AudioBuffer::filled(4)
  copy_buffer(src, tgt, 4)
  inspect(tgt.get(0), content="0.8")
  inspect(tgt.get(1), content="0.8")
  inspect(tgt.get(2), content="0")
  inspect(tgt.get(3), content="0")
}

///|
test "copy_buffer: same length copies all samples" {
  let src = AudioBuffer::filled(4, init=0.5)
  let tgt = AudioBuffer::filled(4, init=1.0)
  copy_buffer(src, tgt, 4)
  assert_true(tgt.every(sample => sample == 0.5))
}

///|
test "copy_buffer: sample_count less than source length" {
  let src = AudioBuffer::filled(4, init=0.9)
  let tgt = AudioBuffer::filled(4, init=1.0)
  copy_buffer(src, tgt, 2)
  inspect(tgt.get(0), content="0.9")
  inspect(tgt.get(1), content="0.9")
  inspect(tgt.get(2), content="0")
  inspect(tgt.get(3), content="0")
}

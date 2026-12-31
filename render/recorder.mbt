///|
/// Write each stereo frame once. Only a completed buffer can be read.
priv struct Recorder {
  pcm : FixedArray[Float]
  mut written : Int32
}

///|
fn Recorder::Recorder(window : Window) -> Recorder {
  { pcm: FixedArray::make(window.frames * 2, 0.0), written: 0, }
}

///|
fn Recorder::append(self : Recorder, block : @moondsp.StereoView) -> Unit {
  let left = block.left
  let right = block.right
  let count = block.length()
  for i in 0..<count {
    self.pcm[(self.written + i) * 2] = left[i]
    self.pcm[(self.written + i) * 2 + 1] = right[i]
  }
  self.written += count
}

///|
fn Recorder::finish(self : Recorder, frames : Int32) -> ArrayView[Float] {
  guard 0 <= frames && frames <= self.written else {
    abort("\{frames} frames of a recording of \{self.written}")
  }
  self.pcm[:frames * 2]
}

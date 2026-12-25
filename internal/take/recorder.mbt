///|
/// Write each stereo frame once. Only a completed buffer can be read.
pub struct Recorder {
  priv pcm : FixedArray[Float]
  priv mut written : Int32
}

///|
pub fn Recorder::Recorder(window : @cuts.Window) -> Recorder {
  { pcm: FixedArray::make(window.frames * 2, 0.0), written: 0, }
}

///|
pub fn Recorder::written(self : Recorder) -> Int32 {
  self.written
}

///|
pub fn Recorder::append(self : Recorder, block : @moondsp.StereoView) -> Unit {
  let left = block.left()
  let right = block.right()
  let count = block.length()
  for i in 0..<count {
    self.pcm[(self.written + i) * 2] = left[i]
    self.pcm[(self.written + i) * 2 + 1] = right[i]
  }
  self.written += count
}

///|
pub fn Recorder::finish(self : Recorder, frames : Int32) -> ArrayView[Float] {
  guard frames <= self.written else { abort("incomplete stereo recording") }
  self.pcm[:frames * 2]
}

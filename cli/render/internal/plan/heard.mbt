///|
/// Remembers in which parts, and in which repetitions of them, a layer was
/// heard. A pattern counts as one part played once.
pub struct Heard {
  priv timeline : Timeline
  /// A bit for each lap, by part. `None` for a part the layer does not play.
  priv laps : FixedArray[FixedArray[UInt32]?]
}

///|
/// One for each of the layers, with nothing heard yet.
pub fn RenderSpec::heard(self : RenderSpec) -> Array[Heard] {
  guard !self.layers.is_empty() else { return [] }
  let timeline = self.timeline
  guard timeline.layout is Song(_) else {
    return self.layers.map(_ => { timeline, laps: [Some([0])], })
  }
  let words = (timeline.laps().count() + 31) / 32
  self.layers.map(layer => {
    timeline,
    laps: FixedArray::makei(timeline.parts.length(), i => {
      if layer.used_in(section=timeline.parts[i].section) {
        Some(FixedArray::make(words, 0))
      } else {
        None
      }
    }),
  })
}

///|
/// Take a note as heard, by the part and repetition that `Onset` gives.
/// Allocates nothing.
pub fn Heard::mark(
  self : Heard,
  part_index~ : Int32,
  repetition~ : Int64,
) -> Unit {
  let (part, lap) = match self.timeline.layout {
    Loop => (0, 0)
    Song(_) => (part_index, repetition.to_int() - 1)
  }
  if self.laps[part] is Some(laps) {
    laps[lap / 32] = laps[lap / 32] | (1U << (lap % 32))
  }
}

///|
fn is_marked(laps : FixedArray[UInt32], lap : Int32) -> Bool {
  (laps[lap / 32] & (1U << (lap % 32))) != 0
}

///|
/// The parts the layer plays without being heard, repetition by repetition in
/// source order. A part cut short by the end of the score is not judged. A
/// silent pattern gives one `None`, since it has no part to name.
pub fn Heard::silent(self : Heard) -> Array[PartRun?] {
  let timeline = self.timeline
  guard timeline.layout is Song(_) else {
    return [
      for laps in self.laps if laps is Some(laps) && !is_marked(laps, 0) => None
    ]
  }
  timeline
  .laps()
  .flat_map(lap => {
    [|
      for i, laps in self.laps if laps is Some(laps) &&
      !is_marked(laps, lap.index) &&
      timeline.run(lap, i) is Some(run) &&
      run.window.coverage is Complete => Some(run)
    |]
  })
  .collect()
}

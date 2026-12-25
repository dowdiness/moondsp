///|
/// The loudest a note may be and still count as silent, on the mix's scale.
/// A quiet ornament stays above it, and a sound cut to nothing below.
const INAUDIBLE_DBFS : Double = -75.0

///|
let inaudible : Double = @math.pow(10.0, INAUDIBLE_DBFS / 20.0)

///|
/// What a layer plays, before the shared bodies, the effects and the master.
#derive(Eq, @debug.Debug)
pub struct Layer {
  name : String
  /// Where it is written, a UTF-16 offset.
  at : Int32?
  /// Over the time of the parts that use it, `None` when no such part is
  /// played, or over all of a pattern.
  level : Level?
  /// Over all of the score, as the mix is measured.
  priv whole : Level
  brightness : Double?
  /// The share of its sound the layer sends to the reverb and the delay, over
  /// its notes weighted by energy. `None` when it makes no sound.
  room : Double?
  delay : Double?
  /// Over each of the render's sections, `None` for one that does not use it.
  sections : ArrayView[Level?]
  /// The parts it plays without a sound, or `None` for a pattern.
  priv silent : Array[@plan.PartRun?]
}

///|
/// The frames where a section starts or ends, with both ends of the score.
fn cuts(spec : @plan.RenderSpec) -> FixedArray[Int32] {
  let cuts = [
    0,
    spec.window.onsets_until,
    ..spec.first_pass.map(run => run.window.start),
    ..spec.first_pass.map(run => run.window.end),
  ]
  cuts.sort()
  cuts.dedup()
  FixedArray::from_array(cuts[:])
}

///|
/// Counts the notes that start between two cuts, in the order they start.
priv struct OnsetCounts {
  cuts : FixedArray[Int32]
  counts : FixedArray[Int32]
  mut stretch : Int32
}

///|
fn OnsetCounts::OnsetCounts(cuts : FixedArray[Int32]) -> OnsetCounts {
  { cuts, counts: FixedArray::make(cuts.length() - 1, 0), stretch: 0, }
}

///|
fn OnsetCounts::add(self : OnsetCounts, at : Int32) -> Unit {
  while at >= self.cuts[self.stretch + 1] &&
        self.stretch + 1 < self.counts.length() {
    self.stretch += 1
  }
  self.counts[self.stretch] += 1
}

///|
fn OnsetCounts::between(
  self : OnsetCounts,
  start : Int32,
  end : Int32,
) -> Int32 {
  for i, count in self.counts; sum = 0 {
    continue if self.cuts[i] >= start && self.cuts[i + 1] <= end {
        sum + count
      } else {
        sum
      }
  } nobreak {
    sum
  }
}

///|
fn OnsetCounts::total(self : OnsetCounts) -> Int32 {
  self.counts.fold(init=0, (a, b) => a + b)
}

///|
/// Sums the voices of one layer.
priv struct LayerMeter {
  source : @mini.ScoreLayer
  onsets : OnsetCounts
  /// The block being rendered, at the mix's gain, and whether a voice added
  /// to it.
  left : FixedArray[Double]
  right : FixedArray[Double]
  mut sounding : Bool
  /// By stretch between two cuts.
  tallies : FixedArray[Tally]
  spectrum : Spectrum
  mut energy : Double
  mut room : Double
  mut delay : Double
  heard : @plan.Heard
}

///|
fn LayerMeter::encloses(self : LayerMeter, onset : @player.Onset) -> Bool {
  self.source.encloses(
    outermost=onset.outermost_serial(),
    depth=onset.definition_count(),
    i => onset.definition_serial(i),
  )
}

///|
/// Measures every layer while the score plays once, without its ring. Bounded by
/// the score, and allocated before the first block.
priv struct Meter {
  spec : @plan.RenderSpec
  layers : FixedArray[LayerMeter]
  /// The frames where a section starts or ends, with both ends of the score.
  cuts : FixedArray[Int32]
  mut stretch : Int32
  mut position : Int32
}

///|
fn Meter::Meter(spec : @plan.RenderSpec) -> Meter {
  let cuts = cuts(spec)
  let heard = spec.heard()
  {
    spec,
    layers: FixedArray::makei(spec.layers.length(), i => {
      source: spec.layers[i],
      onsets: OnsetCounts(cuts),
      left: FixedArray::make(BLOCK, 0.0),
      right: FixedArray::make(BLOCK, 0.0),
      sounding: false,
      tallies: FixedArray::make(cuts.length() - 1, no_sound),
      spectrum: Spectrum(),
      energy: 0.0,
      room: 0.0,
      delay: 0.0,
      heard: heard[i],
    }),
    cuts,
    stretch: 0,
    position: 0,
  }
}

///|
fn Meter::onset(self : Meter, at : Int32, onset : @player.Onset) -> Unit {
  for layer in self.layers {
    if layer.encloses(onset) {
      layer.onsets.add(at)
    }
  }
}

///|
/// Add a voice's slice, `offset` frames into the block, to the layers around
/// its note.
fn Meter::voice(
  self : Meter,
  offset : Int32,
  onset : @player.Onset,
  slice : @moondsp.VoiceSlice,
) -> Unit {
  let mut peak = 0.0
  let mut energy = 0.0
  for i in 0..<slice.frames {
    let left = slice.left(i).to_double()
    let right = slice.right(i).to_double()
    peak = peak.max(left.abs()).max(right.abs())
    energy += left * left + right * right
  }
  guard energy > 0.0 else { return }
  let audible = peak * LOOP_GAIN > inaudible
  let room = energy * slice.reverb_send * slice.reverb_send
  let delay = energy * slice.delay_send * slice.delay_send
  for layer in self.layers {
    guard layer.encloses(onset) else { continue }
    if audible {
      layer.heard.mark(
        part_index=onset.part_index(),
        repetition=onset.repetition(),
      )
    }
    guard !self.is_ringing() else { continue }
    for i in 0..<slice.frames {
      layer.left[offset + i] += slice.left(i).to_double() * LOOP_GAIN
      layer.right[offset + i] += slice.right(i).to_double() * LOOP_GAIN
    }
    layer.sounding = true
    layer.energy += energy
    layer.room += room
    layer.delay += delay
  }
}

///|
/// Whether the score has stopped. Notes can still be heard, but no longer count
/// towards the levels.
fn Meter::is_ringing(self : Meter) -> Bool {
  self.position >= self.spec.window.onsets_until
}

///|
/// Measure the first `frames` of the block the voices were added to.
fn Meter::end_block(self : Meter, frames : Int32) -> Unit {
  guard !self.is_ringing() else { return }
  for done = 0; done < frames; {
    let start = self.position + done
    let phase = start % WINDOW
    let cut = self.cuts[self.stretch + 1]
    let count = (frames - done).min(cut - start).min(WINDOW - phase)
    for layer in self.layers {
      guard layer.sounding else { continue }
      layer.measure(self.stretch, start, phase, done, count)
    }
    let end = start + count
    if phase + count == WINDOW || end == self.cuts[self.cuts.length() - 1] {
      for layer in self.layers {
        layer.spectrum.end_window()
      }
    }
    if end == cut {
      self.stretch += 1
    }
    continue done + count
  }
  for layer in self.layers {
    guard layer.sounding else { continue }
    layer.left.fill(0.0)
    layer.right.fill(0.0)
    layer.sounding = false
  }
  self.position += frames
}

///|
/// Measure `count` frames from `from` in the block, which lie in one stretch
/// and in one window of the spectrum.
fn LayerMeter::measure(
  self : LayerMeter,
  stretch : Int32,
  start : Int32,
  phase : Int32,
  from : Int32,
  count : Int32,
) -> Unit {
  self.tallies[stretch] = for i in 0..<count; tally = self.tallies[stretch] {
    let left = self.left[from + i]
    let right = self.right[from + i]
    self.spectrum.set(phase + i, left, right)
    continue tally +
      Tally::sample(start + i, left) +
      Tally::sample(start + i, right)
  } nobreak {
    tally
  }
}

///|
/// The layer from one cut to another.
fn Meter::level(
  self : Meter,
  layer : LayerMeter,
  start : Int32,
  end : Int32,
  onsets~ : Int32,
) -> Level {
  let tally = for i, tally in layer.tallies; sum = no_sound {
    continue if self.cuts[i] >= start && self.cuts[i + 1] <= end {
        sum + tally
      } else {
        sum
      }
  } nobreak {
    sum
  }
  tally.level(start, end, onsets~)
}

///|
/// The energy-weighted mean of a send, as a level.
fn LayerMeter::share(self : LayerMeter, sent : Double) -> Double? {
  if self.energy > 0.0 {
    Some((sent / self.energy).sqrt())
  } else {
    None
  }
}

///|
/// The layer over the parts that use it, or over all of a pattern.
fn Meter::played(self : Meter, layer : LayerMeter, whole : Level) -> Level? {
  let spec = self.spec
  guard spec.part_count() > 0 else { return Some(whole) }
  let windows = [
    for run in spec.first_pass if layer.source.used_in(section=run.part.section) => {
      run.window
    }
  ]
  guard !windows.is_empty() else { return None }
  let (tally, frames, onsets) = for
    i, tally in layer.tallies
    sum = no_sound, frames = 0, onsets = 0 {
    let (start, end) = (self.cuts[i], self.cuts[i + 1])
    if windows.iter().any(w => w.start <= start && end <= w.end) {
      continue sum + tally,
        frames + end - start,
        onsets + layer.onsets.counts[i]
    }
    continue sum, frames, onsets
  } nobreak {
    (sum, frames, onsets)
  }
  Some({ ..tally.level(0, frames, onsets~), leading_silence: 0, })
}

///|
fn Meter::finish(self : Meter) -> Array[Layer] {
  let spec = self.spec
  spec.layers.mapi((i, source) => {
    let layer = self.layers[i]
    let whole = self.level(
      layer,
      0,
      spec.window.onsets_until,
      onsets=layer.onsets.total(),
    )
    {
      name: source.name(),
      at: source.at(),
      level: self.played(layer, whole),
      whole,
      brightness: if whole.is_audible() {
        layer.spectrum.centroid()
      } else {
        None
      },
      room: layer.share(layer.room),
      delay: layer.share(layer.delay),
      sections: spec.first_pass.map(run => {
        guard source.used_in(section=run.part.section) else { return None }
        Some(
          self.level(
            layer,
            run.window.start,
            run.window.end,
            onsets=layer.onsets.between(run.window.start, run.window.end),
          ),
        )
      })[:],
      // A layer whose turn may still come is not judged.
      silent: match spec.extent {
        LongPass(..) => []
        NoRepeat if layer.onsets.total() == 0 => []
        _ => layer.heard.silent()
      },
    }
  })
}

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
  /// Over the same time.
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
/// Over one of the sections, or over all that is played. `None` where it is not used.
fn Layer::level_in(self : Layer, section : Int32?) -> Level? {
  match section {
    None => self.level
    Some(i) => self.sections[i]
  }
}

///|
/// The frames where a section starts or ends, with both ends of the score.
fn cuts(spec : @plan.RenderSpec) -> FixedArray[Int32] {
  let cuts = [
    0,
    spec.frames,
    ..spec.parts.map(run => run.start),
    ..spec.parts.map(run => run.end),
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
/// What the voices of a layer sent, as energy. `+` joins stretches.
#valtype
priv struct Sends {
  energy : Double
  room : Double
  delay : Double
}

///|
let no_sends : Sends = { energy: 0.0, room: 0.0, delay: 0.0, }

///|
impl Add for Sends with fn add(self, other) {
  {
    energy: self.energy + other.energy,
    room: self.room + other.room,
    delay: self.delay + other.delay,
  }
}

///|
/// How a layer sounds, apart from its level.
priv struct Tone {
  brightness : Double?
  room : Double?
  delay : Double?
}

///|
/// Sums the voices of one layer.
priv struct LayerMeter {
  source : @mini.ScoreLayer
  onsets : OnsetCounts
  /// The last block that was rendered, at the mix's gain, and whether a voice
  /// added to it.
  left : FixedArray[Double]
  right : FixedArray[Double]
  mut sounding : Bool
  /// By stretch between two cuts.
  tallies : FixedArray[Tally]
  centroids : FixedArray[Centroid]
  sends : FixedArray[Sends]
  spectrum : Spectrum
  /// By part, or once for a pattern.
  heard : FixedArray[Bool]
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
/// Measures every layer while the score plays once, without its ring. Played alone, a
/// layer would sound otherwise (ADR-0070). Bounded by the score, and allocated before the
/// first block.
priv struct Meter {
  spec : @plan.RenderSpec
  /// That of the mix.
  gain : Double
  layers : FixedArray[LayerMeter]
  /// The frames where a section starts or ends, with both ends of the score.
  cuts : FixedArray[Int32]
  mut stretch : Int32
  mut position : Int32
}

///|
fn Meter::Meter(spec : @plan.RenderSpec, gain : Double) -> Meter {
  let cuts = cuts(spec)
  {
    spec,
    gain,
    layers: FixedArray::makei(spec.layers.length(), i => {
      source: spec.layers[i],
      onsets: OnsetCounts(cuts),
      left: FixedArray::make(BLOCK, 0.0),
      right: FixedArray::make(BLOCK, 0.0),
      sounding: false,
      tallies: FixedArray::make(cuts.length() - 1, no_sound),
      centroids: FixedArray::make(cuts.length() - 1, no_centroid),
      sends: FixedArray::make(cuts.length() - 1, no_sends),
      spectrum: Spectrum(),
      heard: FixedArray::make(spec.part_count.max(1), false),
    }),
    cuts,
    stretch: 0,
    position: 0,
  }
}

///|
/// Forget the block before.
fn Meter::begin_block(self : Meter) -> Unit {
  for layer in self.layers {
    guard layer.sounding else { continue }
    layer.left.fill(0.0)
    layer.right.fill(0.0)
    layer.sounding = false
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
  let audible = peak * self.gain > inaudible
  for layer in self.layers {
    guard layer.encloses(onset) else { continue }
    if audible {
      // A pattern is played as one part.
      layer.heard[onset.part_index().unwrap_or(0)] = true
    }
    for i in 0..<slice.frames {
      layer.left[offset + i] += slice.left(i).to_double() * self.gain
      layer.right[offset + i] += slice.right(i).to_double() * self.gain
    }
    layer.sounding = true
    guard !self.is_ringing() else { continue }
    self.add_sends(layer, self.position + offset, slice, energy)
  }
}

///|
/// Add what a voice's slice of this energy sends, from this frame on, to the stretches
/// it is heard in.
fn Meter::add_sends(
  self : Meter,
  layer : LayerMeter,
  from : Int32,
  slice : @moondsp.VoiceSlice,
  energy : Double,
) -> Unit {
  let until = from + slice.frames
  for s in self.stretch..<layer.sends.length() {
    guard self.cuts[s] < until else { break }
    let start = self.cuts[s].max(from) - from
    let end = self.cuts[s + 1].min(until) - from
    guard start < end else { continue }
    let energy = if end - start == slice.frames {
      energy
    } else {
      for i in start..<end; sum = 0.0 {
        let left = slice.left(i).to_double()
        let right = slice.right(i).to_double()
        continue sum + left * left + right * right
      } nobreak {
        sum
      }
    }
    layer.sends[s] += {
      energy,
      room: energy * slice.reverb_send * slice.reverb_send,
      delay: energy * slice.delay_send * slice.delay_send,
    }
  }
}

///|
/// Whether the score has stopped. Notes can still be heard, but no longer count
/// towards the levels.
fn Meter::is_ringing(self : Meter) -> Bool {
  self.position >= self.spec.frames
}

///|
/// Measure the first `frames` of the block the voices were added to.
fn Meter::end_block(self : Meter, frames : Int32) -> Unit {
  guard !self.is_ringing() else { return }
  for done = 0; done < frames; {
    let start = self.position + done
    // As in `centroid`.
    let phase = (start - self.cuts[self.stretch]) % WINDOW
    let cut = self.cuts[self.stretch + 1]
    let count = (frames - done).min(cut - start).min(WINDOW - phase)
    for layer in self.layers {
      guard layer.sounding else { continue }
      layer.measure(self.stretch, start, phase, done, count)
    }
    let end = start + count
    if phase + count == WINDOW || end == cut {
      for layer in self.layers {
        layer.centroids[self.stretch] += layer.spectrum.end_window()
      }
    }
    if end == cut {
      self.stretch += 1
    }
    continue done + count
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
/// The stretches between two cuts that `windows` cover, which start and end at cuts.
fn Meter::covered(
  self : Meter,
  windows : ArrayView[(Int32, Int32)],
) -> Array[Int32] {
  [
    for i in 0..<(self.cuts.length() - 1) if windows
    .iter()
    .any(w => w.0 <= self.cuts[i] && self.cuts[i + 1] <= w.1) => i
  ]
}

///|
/// The layer in the time that `windows` cover, without the gaps between them.
fn Meter::level(
  self : Meter,
  layer : LayerMeter,
  windows : ArrayView[(Int32, Int32)],
) -> Level {
  let (tally, frames, onsets) = for
    i in self.covered(windows)
    sum = no_sound, frames = 0, onsets = 0 {
    let (start, end) = (self.cuts[i], self.cuts[i + 1])
    continue sum + layer.tallies[i].later(frames - start),
      frames + end - start,
      onsets + layer.onsets.counts[i]
  } nobreak {
    (sum, frames, onsets)
  }
  tally.level(0, frames, onsets~)
}

///|
/// The same for its tone, whose sends are means weighted by energy, as levels.
fn Meter::tone(
  self : Meter,
  layer : LayerMeter,
  windows : ArrayView[(Int32, Int32)],
) -> Tone {
  let covered = self.covered(windows)
  let { energy, room, delay, } = covered
    .iter()
    .fold(init=no_sends, (sum, i) => sum + layer.sends[i])
  let share = (sent : Double) => {
    if energy > 0.0 {
      Some((sent / energy).sqrt())
    } else {
      None
    }
  }
  {
    brightness: if self.level(layer, windows).is_audible() {
      covered
      .iter()
      .fold(init=no_centroid, (sum, i) => sum + layer.centroids[i])
      .hz()
    } else {
      None
    },
    room: share(room),
    delay: share(delay),
  }
}

///|
/// What each layer of the score measures, also one that no part played uses.
fn Meter::finish(self : Meter) -> Array[Layer] {
  let spec = self.spec
  spec.layers.mapi((i, source) => {
    let layer = self.layers[i]
    let runs = spec.parts.filter(run => source.used_in(section=run.part.section))
    let is_song = spec.part_count > 0
    let windows = if is_song {
      runs.map(run => (run.start, run.end))
    } else {
      [(0, spec.frames)]
    }
    let tone = self.tone(layer, windows)
    {
      name: source.name(),
      at: source.at(),
      level: if windows.is_empty() {
        None
      } else {
        Some(self.level(layer, windows))
      },
      brightness: tone.brightness,
      room: tone.room,
      delay: tone.delay,
      sections: spec.parts.map(run => {
        guard source.used_in(section=run.part.section) else { return None }
        Some(self.level(layer, [(run.start, run.end)]))
      })[:],
      // A layer whose turn may still come is not judged.
      silent: match spec {
        _ if is_song =>
          [
            for run in runs if run.is_whole() && !layer.heard[run.part_index] => {
              Some(run)
            }
          ]
        { range: Some(_), .. } | { extent: LongPass(..), .. } => []
        { extent: NoRepeat, .. } if layer.onsets.total() == 0 => []
        _ => if layer.heard[0] { [] } else { [None] }
      },
    }
  })
}

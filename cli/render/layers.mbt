///|
/// The loudest a note may be and still count as silent, on the mix's scale.
/// A quiet ornament stays above it, and a sound cut to nothing below.
const INAUDIBLE_DBFS : Double = -75.0

///|
/// What a layer plays, before the shared bodies, the effects and the master.
#derive(Eq, @debug.Debug)
pub struct LayerLevel {
  frames : Int32
  peak : Double
  rms : Double
  leading_silence : Int32
  onsets : Int32
}

///|
#derive(Eq, @debug.Debug)
pub struct Layer {
  priv definition : String?
  level : LayerLevel
  brightness : Double?
  /// The share of its sound the layer sends to the reverb and the delay, over
  /// its notes weighted by energy. `None` when it makes no sound.
  room : Double?
  delay : Double?
  /// The layer over the time of each of the render's sections.
  sections : ArrayView[LayerLevel]
  /// The parts it plays without a sound, or `None` for a pattern.
  priv silent : Array[@plan.PartRun?]
}

///|
pub fn Layer::name(self : Layer) -> String {
  self.definition.unwrap_or("(rest)")
}

///|
priv struct OnsetCounts {
  mut total : Int32
  sections : FixedArray[Int32]
}

///|
fn OnsetCounts::OnsetCounts(spec : @plan.RenderSpec) -> OnsetCounts {
  { total: 0, sections: FixedArray::make(spec.first_pass.length(), 0), }
}

///|
fn OnsetCounts::add(self : OnsetCounts, section : Int32?) -> Unit {
  self.total += 1
  if section is Some(i) {
    self.sections[i] += 1
  }
}

///|
/// Sums the voices of one `let`, or those outside every `let`.
priv struct LayerMeter {
  definition : Int64?
  onsets : OnsetCounts
  /// The block being rendered, and whether a voice added to it.
  left : FixedArray[Double]
  right : FixedArray[Double]
  mut sounding : Bool
  /// By stretch between two cuts.
  levels : FixedArray[Level]
  spectrum : Spectrum
  mut energy : Double
  mut room : Double
  mut delay : Double
  /// Whether a note was audible, by the part and repetition that started it.
  heard : FixedArray[Bool]
}

///|
fn LayerMeter::encloses(self : LayerMeter, onset : @player.Onset) -> Bool {
  let count = onset.definition_count()
  guard self.definition is Some(serial) else { return count == 0 }
  for i in 0..<count {
    if onset.definition_serial(i) == serial {
      break true
    }
  } nobreak {
    false
  }
}

///|
/// Measures every layer while the score plays once. Bounded by the score, and
/// allocated before the first block.
priv struct Meter {
  layers : FixedArray[LayerMeter]
  /// Parts in the score, and at least 1: a pattern counts as one part.
  parts : Int32
  /// The frames where a section starts or ends, with both ends of the render.
  cuts : FixedArray[Int32]
  mut stretch : Int32
  mut position : Int32
  /// The voice level above which a note is audible.
  audible : Double
}

///|
fn Meter::Meter(spec : @plan.RenderSpec) -> Meter raise RenderFailure {
  let cuts = [
    0,
    spec.window.frames,
    ..spec.first_pass.map(run => run.window.start),
    ..spec.first_pass.map(run => run.window.end),
  ]
  cuts.sort()
  cuts.dedup()
  let parts = spec.parts.length().max(1)
  let runs = if spec.layers.is_empty() {
    0L
  } else {
    spec.repetitions().max(1).to_int64() * parts.to_int64()
  }
  guard runs <= @int.MAX_VALUE.to_int64() else { raise TooLong }
  {
    layers: FixedArray::makei(spec.layers.length(), i => {
      definition: spec.layers[i].definition().map(id => id.serial()),
      onsets: OnsetCounts(spec),
      left: FixedArray::make(BLOCK, 0.0),
      right: FixedArray::make(BLOCK, 0.0),
      sounding: false,
      levels: FixedArray::make(cuts.length() - 1, no_sound),
      spectrum: Spectrum(),
      energy: 0.0,
      room: 0.0,
      delay: 0.0,
      heard: FixedArray::make(runs.to_int(), false),
    }),
    parts,
    cuts: FixedArray::from_array(cuts[:]),
    stretch: 0,
    position: 0,
    audible: @math.pow(10.0, INAUDIBLE_DBFS / 20.0) / LOOP_GAIN,
  }
}

///|
fn Meter::run_index(
  self : Meter,
  part_index : Int32,
  repetition : Int64,
) -> Int32 {
  if part_index < 0 {
    0
  } else {
    (repetition.to_int() - 1) * self.parts + part_index
  }
}

///|
fn Meter::onset(self : Meter, onset : @player.Onset, section : Int32?) -> Unit {
  for layer in self.layers {
    if layer.encloses(onset) {
      layer.onsets.add(section)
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
  let run = self.run_index(onset.part_index(), onset.repetition())
  let room = energy * slice.reverb_send * slice.reverb_send
  let delay = energy * slice.delay_send * slice.delay_send
  for layer in self.layers {
    guard layer.encloses(onset) else { continue }
    for i in 0..<slice.frames {
      layer.left[offset + i] += slice.left(i).to_double()
      layer.right[offset + i] += slice.right(i).to_double()
    }
    layer.sounding = true
    layer.energy += energy
    layer.room += room
    layer.delay += delay
    if peak > self.audible {
      layer.heard[run] = true
    }
  }
}

///|
/// Measure the first `frames` of the block the voices were added to.
fn Meter::end_block(self : Meter, frames : Int32) -> Unit {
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
  self.levels[stretch] = for i in 0..<count; level = self.levels[stretch] {
    let left = self.left[from + i] * LOOP_GAIN
    let right = self.right[from + i] * LOOP_GAIN
    self.spectrum.set(phase + i, left, right)
    continue level +
      Level::sample(start + i, left) +
      Level::sample(start + i, right)
  } nobreak {
    level
  }
}

///|
/// The layer from one cut to another.
fn Meter::level(
  self : Meter,
  layer : LayerMeter,
  start : Int32,
  end : Int32,
  onsets : Int32,
) -> LayerLevel {
  let level = for i, level in layer.levels; sum = no_sound {
    continue if self.cuts[i] >= start && self.cuts[i + 1] <= end {
        sum + level
      } else {
        sum
      }
  } nobreak {
    sum
  }
  {
    frames: end - start,
    peak: level.peak,
    rms: level.rms(end - start),
    leading_silence: level.first.min(end) - start,
    onsets,
  }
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
fn Meter::finish(self : Meter, spec : @plan.RenderSpec) -> Array[Layer] {
  spec.layers.mapi((i, source) => {
    let layer = self.layers[i]
    let level = self.level(layer, 0, spec.window.frames, layer.onsets.total)
    let silent = if spec.parts.is_empty() {
      [..if !layer.heard[0] { [None] }]
    } else {
      [
        for run in spec.complete_runs() if source.used_in(
          section=run.part.section,
        ) &&
        !layer.heard[self.run_index(run.part_index, run.repetition)] => {
          Some(run)
        }
      ]
    }
    {
      definition: source.name(),
      level,
      brightness: if level.peak > SILENCE {
        layer.spectrum.centroid()
      } else {
        None
      },
      room: layer.share(layer.room),
      delay: layer.share(layer.delay),
      sections: spec.first_pass.mapi((i, run) => {
        self.level(
          layer,
          run.window.start,
          run.window.end,
          layer.onsets.sections[i],
        )
      })[:],
      silent,
    }
  })
}

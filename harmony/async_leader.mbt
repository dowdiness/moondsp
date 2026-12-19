///|
#non_exhaustive
#derive(Eq, Debug)
pub(all) suberror AsyncHarmonyError {
  EmptyRoots
  EmptyColors
  InvalidPeriod(Int32)
  InvalidVoiceRange(low~ : Int32, high~ : Int32)
  InvalidVoiceCount(Int32)
  UnsatisfiableVoicing
}

///|
#derive(Eq, Hash, Debug)
pub(all) enum HarmonyChange {
  Unchanged
  RootChanged
  ColorChanged
  BothChanged
}

///|
pub impl Default for HarmonyChange with fn default() {
  Unchanged
}

///|
/// Memoryless asynchronous harmonic progression (position-indexed pure function).
pub struct HarmonyCycle {
  priv roots : FixedArray[@pitch.MidiNote]
  priv root_steps : Int32
  priv colors : FixedArray[PitchSet]
  priv color_steps : Int32
}

///|
pub fn HarmonyCycle::HarmonyCycle(
  roots : ArrayView[@pitch.MidiNote],
  root_steps~ : Int32,
  colors : ArrayView[PitchSet],
  color_steps~ : Int32,
) -> HarmonyCycle raise AsyncHarmonyError {
  if roots.length() == 0 {
    raise EmptyRoots
  }
  if colors.length() == 0 {
    raise EmptyColors
  }
  if root_steps <= 0 {
    raise InvalidPeriod(root_steps)
  }
  if color_steps <= 0 {
    raise InvalidPeriod(color_steps)
  }
  let r_arr = FixedArray::makei(roots.length(), fn(i) { roots[i] })
  let c_arr = FixedArray::makei(colors.length(), fn(i) { colors[i] })
  { roots: r_arr, root_steps, colors: c_arr, color_steps, }
}

///|
pub fn HarmonyCycle::root_count(self : HarmonyCycle) -> Int32 {
  self.roots.length()
}

///|
pub fn HarmonyCycle::color_count(self : HarmonyCycle) -> Int32 {
  self.colors.length()
}

///|
pub fn HarmonyCycle::sample_root(
  self : HarmonyCycle,
  step : Int32,
) -> @pitch.MidiNote {
  let len = self.roots.length()
  let idx = (step / self.root_steps % len + len) % len
  self.roots[idx]
}

///|
pub fn HarmonyCycle::sample_color(
  self : HarmonyCycle,
  step : Int32,
) -> PitchSet {
  let len = self.colors.length()
  let idx = (step / self.color_steps % len + len) % len
  self.colors[idx]
}

///|
pub fn HarmonyCycle::detect_change(
  self : HarmonyCycle,
  step : Int32,
) -> HarmonyChange {
  let r_hit = step % self.root_steps == 0
  let c_hit = step % self.color_steps == 0
  match (r_hit, c_hit) {
    (true, true) => BothChanged
    (true, false) => RootChanged
    (false, true) => ColorChanged
    (false, false) => Unchanged
  }
}

///|
#derive(Eq, Debug)
pub(all) struct VoiceRange {
  low : @pitch.MidiNote
  high : @pitch.MidiNote
  center : @pitch.MidiNote
  min_bottom_gap : Int32
  max_span : Int32
}

///|
pub impl Default for VoiceRange with fn default() {
  {
    low: @pitch.MidiNote::assume_valid(50), // D3
    high: @pitch.MidiNote::assume_valid(78), // F#5
    center: @pitch.MidiNote::assume_valid(63), // Eb4
    min_bottom_gap: 3,
    max_span: 21,
  }
}

///|
/// Pure 4-voice Mealy machine for real-time zero-allocation voice leading.
/// Always holds a valid, resolved 4-voice voicing by construction — no uninitialized state.
pub struct VoiceLeader {
  priv low : Int32
  priv high : Int32
  priv mut center : Int32
  priv min_bottom_gap : Int32
  priv max_span : Int32
  priv current : FixedArray[Int32] // length 4, always valid MIDI & sorted ascending
  priv cand_notes : FixedArray[Int32] // 4 * 4 = 16
  priv cand_counts : FixedArray[Int32] // length 4
  priv work : FixedArray[Int32] // length 4
  priv best : FixedArray[Int32] // length 4
}

///|
fn sort4_in_place(w : FixedArray[Int32]) -> Unit {
  if w[0] > w[1] {
    let t = w[0]
    w[0] = w[1]
    w[1] = t
  }
  if w[2] > w[3] {
    let t = w[2]
    w[2] = w[3]
    w[3] = t
  }
  if w[0] > w[2] {
    let t = w[0]
    w[0] = w[2]
    w[2] = t
  }
  if w[1] > w[3] {
    let t = w[1]
    w[1] = w[3]
    w[3] = t
  }
  if w[1] > w[2] {
    let t = w[1]
    w[1] = w[2]
    w[2] = t
  }
}

///|
fn iabs32(x : Int32) -> Int32 {
  if x < 0 {
    -x
  } else {
    x
  }
}

///|
fn VoiceLeader::solve(
  self : VoiceLeader,
  target : PitchSet,
  use_prev : Bool,
) -> Bool raise AsyncHarmonyError {
  let n = target.size()
  if n != 4 {
    raise InvalidVoiceCount(n)
  }
  let mut rem = target.bits()
  let mut n_pcs = 0
  while rem != 0U {
    let pc = rem.ctz()
    let base = n_pcs * 4
    let mut cnt = 0
    let low_pc = (self.low % 12 + 12) % 12
    let mut m = self.low + (pc - low_pc + 12) % 12
    while m <= self.high && cnt < 4 {
      self.cand_notes[base + cnt] = m
      cnt += 1
      m += 12
    }
    self.cand_counts[n_pcs] = cnt
    n_pcs += 1
    rem = rem & (rem - 1U)
  }
  let c0 = self.cand_counts[0]
  let c1 = self.cand_counts[1]
  let c2 = self.cand_counts[2]
  let c3 = self.cand_counts[3]
  if c0 == 0 || c1 == 0 || c2 == 0 || c3 == 0 {
    raise UnsatisfiableVoicing
  }

  let mut best_cost = 1_000_000_000
  let mut found = false
  let w = self.work
  let prev = self.current

  for i0 in 0..<c0 {
    let n0 = self.cand_notes[i0]
    for i1 in 0..<c1 {
      let n1 = self.cand_notes[4 + i1]
      for i2 in 0..<c2 {
        let n2 = self.cand_notes[8 + i2]
        for i3 in 0..<c3 {
          let n3 = self.cand_notes[12 + i3]
          w[0] = n0
          w[1] = n1
          w[2] = n2
          w[3] = n3
          sort4_in_place(w)

          let span = w[3] - w[0]
          if span < 8 || span > self.max_span {
            continue
          }
          if w[1] - w[0] < self.min_bottom_gap {
            continue
          }

          let sum = w[0] + w[1] + w[2] + w[3]
          let center_cost = iabs32(sum - self.center * 4)
          let mut spacing_cost = 0
          for k in 0..<3 {
            let gap = w[k + 1] - w[k]
            if gap == 1 {
              spacing_cost += 22
            } else if gap > 9 {
              spacing_cost += (gap - 9) * 6
            }
          }

          let cost = if !use_prev {
            center_cost + spacing_cost
          } else {
            let mut move_cost = 0
            for k in 0..<4 {
              let d = iabs32(w[k] - prev[k])
              if d == 0 {
                move_cost -= 7
              } else if d <= 2 {
                move_cost += d * 7
              } else {
                move_cost += d * 16
              }
            }
            move_cost + center_cost / 2 + spacing_cost
          }

          if cost < best_cost {
            best_cost = cost
            self.best[0] = w[0]
            self.best[1] = w[1]
            self.best[2] = w[2]
            self.best[3] = w[3]
            found = true
          }
        }
      }
    }
  }

  if !found {
    raise UnsatisfiableVoicing
  }
  let mut changed = !use_prev
  for k in 0..<4 {
    if self.current[k] != self.best[k] {
      changed = true
    }
    self.current[k] = self.best[k]
  }
  changed
}

///|
pub fn VoiceLeader::VoiceLeader(
  initial : PitchSet,
  range~ : VoiceRange = Default::default(),
) -> VoiceLeader raise AsyncHarmonyError {
  let lo = range.low.number()
  let hi = range.high.number()
  if hi - lo < 12 || range.min_bottom_gap < 0 || range.max_span < 8 {
    raise InvalidVoiceRange(low=lo, high=hi)
  }
  let leader : VoiceLeader = {
    low: lo,
    high: hi,
    center: range.center.number(),
    min_bottom_gap: range.min_bottom_gap,
    max_span: range.max_span,
    current: FixedArray::make(4, 0),
    cand_notes: FixedArray::make(16, 0),
    cand_counts: FixedArray::make(4, 0),
    work: FixedArray::make(4, 0),
    best: FixedArray::make(4, 0),
  }
  let _ = leader.solve(initial, false)
  leader
}

///|
pub fn VoiceLeader::shift_center(
  self : VoiceLeader,
  center : @pitch.MidiNote,
) -> Unit {
  self.center = center.number()
}

///|
#alias("_[_]")
pub fn VoiceLeader::at(self : VoiceLeader, index : Int32) -> @pitch.MidiNote {
  @pitch.MidiNote::assume_valid(self.current[index])
}

///|
pub fn VoiceLeader::pitch_set(self : VoiceLeader) -> PitchSet {
  let mut mask = 0U
  for i in 0..<4 {
    let pc = (self.current[i] % 12 + 12) % 12
    mask = mask | (1U << pc)
  }
  PitchSet::from_bits(mask)
}

///|
/// Resolve a 4-note PitchSet with minimal movement (0 alloc).
/// Strictly idempotent: returns false iff target == self.pitch_set().
/// Fails closed with InvalidVoiceCount or UnsatisfiableVoicing on invalid input.
pub fn VoiceLeader::resolve(
  self : VoiceLeader,
  target : PitchSet,
) -> Bool raise AsyncHarmonyError {
  if self.pitch_set() == target {
    return false
  }
  self.solve(target, true)
}

///|
/// Follow a pure HarmonyCycle at `step`, resolving voicing only when color changes.
pub fn VoiceLeader::follow(
  self : VoiceLeader,
  cycle : HarmonyCycle,
  step : Int32,
) -> HarmonyChange raise AsyncHarmonyError {
  let change = cycle.detect_change(step)
  match change {
    ColorChanged | BothChanged => {
      let _ = self.resolve(cycle.sample_color(step))
    }
    Unchanged | RootChanged => ()
  }
  change
}

///|
/// Pick a tone locked to the current 4-voice voicing (0 alloc, fails closed on MIDI bounds).
pub fn VoiceLeader::pick_tone(
  self : VoiceLeader,
  degree : Int32,
  octave_shift~ : Int32 = 0,
) -> @pitch.MidiNote raise @pitch.InvalidMidiNote {
  let idx = (degree % 4 + 4) % 4
  @pitch.MidiNote(self.current[idx] + octave_shift * 12)
}

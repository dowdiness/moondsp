///|
/// How far a sound has to fall to be over, in nepers: 75 dB.
const FALL : Double = 8.634694098727671

///|
/// What is known of the signal of one node.
priv struct Heard {
  /// The seconds from the end of the note to its own end, while no loop gives anything
  /// back. Below 0: it has only what a loop gives back.
  end : Double
  /// It stays between this and its negative.
  level : Double
  /// Of each open loop, by the `Ago` that reads what is not there yet: how much of that
  /// this signal has at most, and how many seconds later.
  loops : Map[Int32, (Double, Double)]
}

///|
/// `self` after something that changes its level by `gain` at most and adds `seconds`.
fn Heard::then(self : Heard, gain : Double, seconds : Double) -> Heard {
  {
    end: self.end + seconds,
    level: times(self.level, gain),
    loops: self.loops.map((_, loop_) => {
      (times(loop_.0, gain), loop_.1 + seconds)
    }),
  }
}

///|
/// How much is left of `self` when a factor is multiplied with it.
fn Heard::times(self : Heard, factor : Heard) -> Heard {
  let loops = self.loops.map((_, loop_) => {
    (times(loop_.0, factor.level), loop_.1)
  })
  for ago, loop_ in factor.loops {
    let (gain, seconds) = loop_
    let gain = times(gain, self.level)
    // What is in both is multiplied with itself, and nothing says how much that is.
    loops[ago] = if loops.contains(ago) {
      (never, never)
    } else {
      (gain, seconds)
    }
  }
  {
    end: self.end.min(factor.end),
    level: times(self.level, factor.level),
    loops,
  }
}

///|
fn Heard::plus(self : Heard, other : Heard) -> Heard {
  let loops = self.loops.copy()
  for ago, loop_ in other.loops {
    let (gain, seconds) = loops.get(ago).unwrap_or((0.0, 0.0))
    loops[ago] = (gain + loop_.0, seconds.max(loop_.1))
  }
  { end: self.end.max(other.end), level: self.level + other.level, loops, }
}

///|
/// `self` when `source` is what the `Ago` at `ago` reads.
fn Heard::hearing(self : Heard, ago : Int32, source : Heard) -> Heard {
  guard self.loops.get(ago) is Some((gain, seconds)) else { return self }
  let loops = self.loops.copy()
  loops.remove(ago)
  let rest = { ..self, loops, }
  if gain == 0.0 {
    rest
  } else {
    rest.plus(source.then(gain, seconds))
  }
}

///|
/// `self` when it is what each `Ago` of `closing` reads.
fn Heard::closing(self : Heard, closing : Array[Int32]) -> Heard {
  // They give something back together, the last of them after its time.
  let mut share = 0.0
  let mut time = 0.0
  let others = self.loops.copy()
  for ago in closing {
    if self.loops.get(ago) is Some((gain, seconds)) {
      share += gain
      time = time.max(seconds)
      others.remove(ago)
    }
  }
  let sum = sum_of_turns(share)
  let ring = times(turns(share), time)
  { ..self, loops: others, }.then(sum, ring)
}

///|
/// How much all turns are together, of something that keeps `share` of its level in each.
fn sum_of_turns(share : Double) -> Double {
  if share < 1.0 {
    1.0 / (1.0 - share)
  } else {
    never
  }
}

///|
/// How many times something goes around that keeps `share` of its level each time, until
/// all that is still to come adds up to 75 dB less than it.
fn turns(share : Double) -> Double {
  if share == 0.0 {
    0.0
  } else if share < 1.0 {
    ((FALL - @math.ln(1.0 - share)) / -@math.ln(share)).ceil()
  } else {
    never
  }
}

///|
/// An upper bound of the seconds from the end of a note, however short, to the end of what
/// `nodes` make of it, or `None` if nothing says that it ends. What goes into an
/// `ExternalInput` ends with the note. `values` is all that a parameter of a node can be
/// that has this value by itself.
///
/// It is read from the parts: a product is over when one factor is, a sum when both terms
/// are, and a loop when so little is left of a turn that 75 dB are gone.
pub fn tail(
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Double? {
  guard find_single_output_index(nodes) is Some(output) else { return None }
  let loops = AgoLoops(nodes)
  let { order, feedback_edges, .. } = GraphOrder(nodes, loops, output)
  // Nobody knows what a loop without an `Ago` gives back.
  guard feedback_edges.is_empty() else { return None }
  let all_values = values
  let heard = FixedArray::make(nodes.length(), Heard::{
    end: 0.0,
    level: 0.0,
    loops: Map([]),
  })
  // Each `Ago` of a loop that is closed, in that order.
  let closed : Array[Int32] = []
  for i in order {
    let node = nodes[i]
    let values = (param, own) => values(i, param, own)
    // What does not end by itself, and what an envelope gives.
    let lasting = level => { end: never, level, loops: Map([]), }
    let envelope = end => { end, level: 1.0, loops: Map([]), }
    let signal = match node {
      Constant(value~) =>
        {
          end: if value == 0.0 {
            0.0
          } else {
            never
          },
          level: value.abs(),
          loops: Map([]),
        }
      Param(default~) =>
        lasting(greatest(values(Value, default).map(x => x.abs())))
      ExternalInput(_) => { end: 0.0, level: never, loops: Map([]), }
      Oscillator(_) | Noise(_) => lasting(1.0)
      Vibrato(_) | SamplePlayer(_) => lasting(never)
      Adsr(release~, ..) => envelope(greatest(values(Release, release)))
      Decay(time~) => envelope(greatest(values(Decay, time)))
      Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~) => {
        let decay = values(Decay, decay)
        let release = values(Release, release)
        let falls_to_0 = !never_ends(decay) &&
          values(Sustain, sustain).all(level => level == 0.0)
        if ends_with_note || !never_ends(release) || falls_to_0 {
          // Each part is at most once on its way out.
          envelope(
            longest(values(Attack, attack)) +
            longest(values(Hold, hold)) +
            longest(decay) +
            longest(release) +
            @dsp.EDGE_SECONDS,
          )
        } else {
          lasting(1.0)
        }
      }
      Filter(input~, cutoff~, q~, mode~) => {
        let resonances = values(Q, q)
        let cutoffs = match nodes[cutoff] {
          Constant(value~) => [value]
          Param(default~) => all_values(cutoff, Value, default)
          _ => [0.0]
        }
        heard[input].then(
          if mode is BandPass {
            1.0
          } else {
            greatest(resonances.map(resonance_peak))
          },
          greatest(resonances.map(slowness)) * FALL / lowest_turn(cutoffs),
        )
      }
      Delay(input~, delay_time~, feedback~, ..) => {
        let share = greatest(values(Feedback, feedback).map(x => x.abs()))
        let time = greatest(values(DelayTime, delay_time))
        heard[input].then(sum_of_turns(share), times(time, 1.0 + turns(share)))
      }
      Ago(input~, longest~, ..) =>
        if !loops.closes[i] {
          heard[input].then(1.0, longest)
        } else {
          { end: -never, level: never, loops: Map([(i, (1.0, longest))]), }
        }
      Gain(input~, envelope~, amount~) => {
        let amount = greatest(values(Gain, amount).map(x => x.abs()))
        let signal = heard[input].then(amount, 0.0)
        match envelope {
          Some(envelope) => signal.times(heard[envelope])
          None => signal
        }
      }
      Mul(left~, right~) => heard[left].times(heard[right])
      Mix(left~, right~) => heard[left].plus(heard[right])
      Clip(input~, ..)
      | Output(input~)
      | Pan(input~, ..)
      | StereoMixDown(input~) => heard[input]
    }
    let mut signal = signal
    // This is outside of a loop that is closed, and hears it.
    for ago in closed {
      if nodes[ago] is Ago(input~, ..) {
        signal = signal.hearing(ago, heard[input])
      }
    }
    let closing = loops.closing.filter(ago => {
      nodes[ago] is Ago(input~, ..) && input == i
    })
    heard[i] = signal.closing(closing)
    closed.append(closing[:])
  }
  let end = heard[output].end
  if end < never {
    Some(end.max(0.0))
  } else {
    None
  }
}

///|
let never : Double = @double.infinity

///|
/// Of those that end.
fn longest(times : Array[Double]) -> Double {
  greatest(times.filter(time => time < @dsp.FOREVER))
}

///|
fn greatest(times : Array[Double]) -> Double {
  times.iter().fold(init=0.0, (x, y) => x.max(y))
}

///|
/// Whether one of them can be a part that the shape does not have.
fn never_ends(times : Array[Double]) -> Bool {
  times.any(time => time >= @dsp.FOREVER)
}

///|
/// In how many turns of the cutoff, over 2 pi, the slowest part of a filter falls by one
/// neper, at most.
fn slowness(q : Double) -> Double {
  (2.0 * q).max(1.0 / q)
}

///|
/// 2 pi times the lowest cutoff that a filter has with any of these.
fn lowest_turn(cutoffs : Array[Double]) -> Double {
  let lowest = cutoffs.iter().fold(init=never, (x, y) => x.min(y))
  2.0 * @math.PI * lowest.max(@dsp.MIN_SIGNAL_CUTOFF_HZ.to_double())
}

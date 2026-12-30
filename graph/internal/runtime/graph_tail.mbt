///|
/// What is known of the signal of one node.
priv struct Heard {
  /// The seconds from the end of the note to its own end, while no loop gives anything
  /// back. Below 0: it has only what a loop gives back.
  end : Double
  /// The number that it is from then on. `None`: it is another than 0, or what a score sets.
  rest : Float?
  /// Of each open loop, by the `Ago` that reads what is not there yet: how much of that
  /// this signal has at most, and how many seconds later.
  loops : Map[Int32, (Double, Double)]
}

///|
/// What does not depend on a loop.
fn Heard::until(end : Double) -> Heard {
  { end, rest: Some(0.0), loops: Map([]), }
}

///|
/// Whether it comes to silence.
fn Heard::is_over(self : Heard) -> Bool {
  self.rest is Some(0.0)
}

///|
/// `self` after something that changes its level by `gain` at most, adds `seconds` and
/// leaves silence silent. It makes an unknown number of another one.
fn Heard::then(self : Heard, gain : Double, seconds : Double) -> Heard {
  {
    end: self.end + seconds,
    rest: if self.is_over() {
      Some(0.0)
    } else {
      None
    },
    loops: self.loops.map((_, loop_) => {
      (times(loop_.0, gain), loop_.1 + seconds)
    }),
  }
}

///|
/// `self`, which is `most` at most, multiplied with `factor`, which is `factor_most`. What
/// one of them silences is over for good if each note `starts_anew`. Otherwise the next note
/// can bring it back.
fn Heard::times(
  self : Heard,
  most : Double,
  factor : Heard,
  factor_most : Double,
  starts_anew~ : Bool,
) -> Heard {
  let loops = self.then(factor_most, 0.0).loops
  for ago, loop_ in factor.then(most, 0.0).loops {
    // What is in both is multiplied with itself, and nothing says how much that is.
    loops[ago] = if loops.contains(ago) { (never, never) } else { loop_ }
  }
  let end = match (self.is_over(), factor.is_over()) {
    _ if !starts_anew && self.end.max(factor.end) < never =>
      self.end.max(factor.end)
    (true, true) => self.end.min(factor.end)
    (true, false) => self.end
    (false, true) => factor.end
    (false, false) => self.end.max(factor.end)
  }
  let rest = if self.is_over() || factor.is_over() {
    Some((0.0 : Float))
  } else {
    known(self.rest, factor.rest, (x, y) => x * y)
  }
  { end, rest, loops, }
}

///|
fn Heard::plus(self : Heard, other : Heard) -> Heard {
  self.beside(other, known(self.rest, other.rest, (x, y) => x + y))
}

///|
/// `f` of two numbers, if both are known.
fn known(a : Float?, b : Float?, f : (Float, Float) -> Float) -> Float? {
  match (a, b) {
    (Some(a), Some(b)) => Some(f(a, b))
    _ => None
  }
}

///|
/// Something of both that is `rest` once both stand still, and moves no more than their sum.
fn Heard::beside(self : Heard, other : Heard, rest : Float?) -> Heard {
  let loops = self.loops.copy()
  for ago, loop_ in other.loops {
    let (gain, seconds) = loops.get(ago).unwrap_or((0.0, 0.0))
    loops[ago] = (gain + loop_.0, seconds.max(loop_.1))
  }
  { end: self.end.max(other.end), rest, loops, }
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
/// `self` when it is what each `Ago` of `closing` reads. `growing` says which of them could
/// get louder at every turn.
fn Heard::closing(
  self : Heard,
  closing : Array[Int32],
  growing : FixedArray[Bool],
) -> Heard {
  guard !closing.is_empty() else { return self }
  // They give something back together, the last of them after its time.
  let mut share = 0.0
  let mut time = 0.0
  let others = self.loops.copy()
  for ago in closing {
    if self.loops.get(ago) is Some((gain, seconds)) {
      share += if growing[ago] { never } else { gain }
      time = time.max(seconds)
      others.remove(ago)
    }
  }
  let sum = sum_of_turns(share)
  let ring = times(@dsp.turns(share), time)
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
/// The seconds from the end of a note to the end of a `Shape`, at most. `values` is all that
/// a part of it can be that has this value by itself.
fn shape_end(
  shape : DspNode[Int32],
  values : (NodeParam, Double) -> Array[Double],
) -> Double {
  guard shape
    is Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~) else {
    abort("no shape")
  }
  let decay = values(Decay, decay)
  let release = values(Release, release)
  let falls_to_0 = !never_ends(decay) &&
    values(Sustain, sustain).all(level => level == 0.0)
  if ends_with_note || !never_ends(release) || falls_to_0 {
    // Each part is at most once on its way out.
    longest(values(Attack, attack)) +
    longest(values(Hold, hold)) +
    longest(decay) +
    longest(release) +
    @dsp.EDGE_SECONDS
  } else {
    never
  }
}

///|
/// Whether something in `nodes` goes on by itself, without a note that is held. So what they
/// give depends on all that they have played. `values` is as for `tail`.
pub fn moves(
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Bool {
  for i, node in nodes {
    let goes_on = match node {
      Oscillator(_) | Noise(_) | Vibrato(_) => true
      Shape(_) =>
        shape_end(node, (param, own) => values(i, param, own)) == never
      _ => false
    }
    if goes_on {
      return true
    }
  }
  false
}

///|
/// An upper bound of the seconds from the end of a note, however short, to the end of what
/// `nodes` make of it, or `None` if nothing says that it ends. What goes into an
/// `ExternalInput` ends with the note. `values` is all that a parameter of a node can be
/// that has this value by itself.
///
/// It is read from the parts: a product is over when one factor is, a sum when both terms
/// are, and a loop when so little is left of a turn that 75 dB are gone. Where all notes go
/// through `nodes`, the end is that of what another note can still bring back.
pub fn tail(
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Double? {
  guard find_single_output_index(nodes) is Some(output) else { return None }
  let loops = AgoLoops(nodes)
  let { order, feedback_edges, .. } = GraphOrder(nodes, loops, output)
  // Nobody knows what a loop without an `Ago` gives back.
  guard feedback_edges.is_empty() else { return None }
  let growth = LoopGrowth(loops, nodes, order, feedback_edges, values)
  let growing = growth.growing()
  let { ranges, .. } = growth
  // Of the numbers that a node can give, or 0 if it moves by itself.
  let lowest = (index : Int32) => {
    let numbers = match nodes[index] {
      Constant(value~) => [value]
      Param(default~) => values(index, Value, default)
      _ => [0.0]
    }
    numbers.iter().fold(init=never, (x, y) => x.min(y))
  }
  let starts_anew = !nodes.any(node => node is ExternalInput(_))
  let heard = FixedArray::make(nodes.length(), Heard::until(0.0))
  // Each `Ago` of a loop that is closed, in that order.
  let closed : Array[Int32] = []
  for i in order {
    let node = nodes[i]
    let values = (param, own) => values(i, param, own)
    let signal = match node {
      ExternalInput(_) => Heard::until(0.0)
      Constant(value~) =>
        { ..Heard::until(0.0), rest: Some(Float::from_double(value)), }
      // It remembers nothing.
      Param(_) => { ..Heard::until(0.0), rest: None, }
      Oscillator(_) | Noise(_) | Vibrato(_) | SamplePlayer(_) =>
        Heard::until(never)
      Adsr(release~, ..) => Heard::until(greatest(values(Release, release)))
      Decay(time~) => Heard::until(greatest(values(Decay, time)))
      Shape(_) => Heard::until(shape_end(node, values))
      Filter(input~, cutoff~, q~, mode~) => {
        let resonances = values(Q, q)
        heard[input].then(
          loudest_pitch(mode, resonances),
          greatest(resonances.map(slowness)) *
          @dsp.FALL /
          turn_of(lowest(cutoff)),
        )
      }
      Delay(input~, delay_time~, feedback~, ..) => {
        let share = greatest(values(Feedback, feedback).map(x => x.abs()))
        let time = greatest(values(DelayTime, delay_time))
        heard[input].then(
          sum_of_turns(share),
          times(time, 1.0 + @dsp.turns(share)),
        )
      }
      Ago(input~, longest~, ..) =>
        if !loops.closes[i] {
          heard[input].then(1.0, longest)
        } else {
          { ..Heard::until(-never), loops: Map([(i, (1.0, longest))]), }
        }
      Gain(input~, envelope~, amount~) => {
        let range = growth.range_of_param(i, Gain, amount)
        let amount = range.size()
        let signal = if range.least == range.most {
          let gain = Float::from_double(range.least)
          let rest = heard[input].rest.map(rest => rest * gain)
          { ..heard[input].then(amount, 0.0), rest, }
        } else {
          heard[input].then(amount, 0.0)
        }
        match envelope {
          Some(envelope) =>
            signal.times(
              times(ranges[input].size(), amount),
              heard[envelope],
              ranges[envelope].size(),
              starts_anew~,
            )
          None => signal
        }
      }
      Mul(left~, right~) =>
        heard[left].times(
          ranges[left].size(),
          heard[right],
          ranges[right].size(),
          starts_anew~,
        )
      Mix(left~, right~) => heard[left].plus(heard[right])
      Calculate(left~, right~, calculation~) => {
        let (a, b) = (heard[left], heard[right])
        let rest = known(a.rest, b.rest, (x, y) => calculation.of(x, y))
        match calculation {
          Max | Min => a.beside(b, rest)
          Divide => {
            // A product with 1 over the divisor, which is never 0. Nothing says how much
            // louder that gets by a loop.
            let over = {
              ..b,
              rest: Some((1.0 : Float)),
              loops: b.loops.map((_, loop_) => (never, loop_.1)),
            }
            let most = 1.0 / ranges[right].nearest().max(@dsp.LEAST_DIVISOR)
            let part = a.times(ranges[left].size(), over, most, starts_anew~)
            if a.is_over() {
              part
            } else {
              { ..part, rest, }
            }
          }
        }
      }
      Waveshape(input~, curve~, amount~) =>
        heard[input].then(curve.most_gain(ranges[amount].most), 0.0)
      // The last value is held until the next moment.
      SampleHold(input~, rate~) =>
        heard[input].then(
          1.0,
          1.0 / lowest(rate).max(@dsp.MIN_HOLD_RATE_HZ.to_double()),
        )
      Output(input~) => heard[input]
      Clip(input~, ..) | Pan(input~, ..) | StereoMixDown(input~) =>
        heard[input].then(1.0, 0.0)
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
    heard[i] = signal.closing(closing, growing)
    closed.append(closing[:])
  }
  let { end, rest, .. } = heard[output]
  if end < never && rest is Some(0.0) {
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
/// 2 pi times the cutoff that a filter has if it is given this one.
fn turn_of(cutoff : Double) -> Double {
  2.0 * @math.PI * cutoff.max(@dsp.MIN_SIGNAL_CUTOFF_HZ.to_double())
}

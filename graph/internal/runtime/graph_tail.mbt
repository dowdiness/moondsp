///|
/// What is known of the signal of one node.
priv struct Heard {
  /// The seconds from the end of the note to its own end, while no loop gives anything
  /// back. Below 0: it has only what a loop gives back.
  end : Double
  /// What it is from then on.
  rest : Float
  /// Of each open loop, by the `Ago` that reads what is not there yet: how much of that
  /// this signal has at most, and how many seconds later.
  loops : Map[Int32, (Double, Double)]
}

///|
/// What does not depend on a loop.
fn Heard::until(end : Double) -> Heard {
  { end, rest: 0.0, loops: Map([]), }
}

///|
/// `self` after something that changes its level by `gain` at most, adds `seconds` and
/// leaves silence silent. Nothing is known of what it makes of another number.
fn Heard::then(self : Heard, gain : Double, seconds : Double) -> Heard {
  {
    end: if self.rest == 0.0 {
      self.end + seconds
    } else {
      never
    },
    rest: 0.0,
    loops: self.loops.map((_, loop_) => {
      (times(loop_.0, gain), loop_.1 + seconds)
    }),
  }
}

///|
/// `self`, which is `most` at most, multiplied with `factor`, which is `factor_most`.
fn Heard::times(
  self : Heard,
  most : Double,
  factor : Heard,
  factor_most : Double,
) -> Heard {
  let loops = self.then(factor_most, 0.0).loops
  for ago, loop_ in factor.then(most, 0.0).loops {
    // What is in both is multiplied with itself, and nothing says how much that is.
    loops[ago] = if loops.contains(ago) { (never, never) } else { loop_ }
  }
  let end = match (self.rest == 0.0, factor.rest == 0.0) {
    (true, true) => self.end.min(factor.end)
    (true, false) => self.end
    (false, true) => factor.end
    (false, false) => self.end.max(factor.end)
  }
  { end, rest: self.rest * factor.rest, loops, }
}

///|
fn Heard::plus(self : Heard, other : Heard) -> Heard {
  self.beside(other, self.rest + other.rest)
}

///|
/// Something of both that is `rest` once both stand still, and moves no more than their sum.
fn Heard::beside(self : Heard, other : Heard, rest : Float) -> Heard {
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
  seconds_until(Silent, nodes, values)
}

///|
/// An upper bound of the seconds after which what went into `nodes` makes no difference to
/// what they give, or `None` if nothing says that it ever ends to make one. `values` is as
/// for `tail`.
///
/// Silence says nothing of this: the next note can bring back what a product silenced. So a
/// node depends on all that one of its inputs does. What goes on by itself, as a wave, is
/// as it is because of when it started.
pub fn forgets_after(
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Double? {
  seconds_until(Forgotten, nodes, values)
}

///|
priv enum End {
  /// Of what is heard after a note.
  Silent
  /// Of the difference that something in the past makes.
  Forgotten
}

///|
/// What depends on all that `inputs` do. `self` was made of them, each as long as the longest
/// of them.
fn Heard::depending_on(self : Heard, inputs : Array[Heard]) -> Heard {
  // What a loop gives back in another way than as a signal, nobody knows.
  let is_known = inputs.all(input => {
    input.loops.keys().all(ago => self.loops.contains(ago))
  })
  { ..self, end: if is_known { self.end } else { never }, rest: 0.0, }
}

///|
/// Whether the notes move what the node at `index` gives.
fn is_moved(nodes : Array[DspNode[Int32]], index : Int32) -> Bool {
  let reached = FixedArray::make(nodes.length(), false)
  @model.mark_reachable(nodes, reached, index)
  for i, node in nodes {
    if reached[i] && node is (ExternalInput(_) | Shape(_) | Adsr(_)) {
      return true
    }
  }
  false
}

///|
/// Whether nothing in `nodes` keeps anything but silence once what goes in, and every shape,
/// has been over for long. One that was just started, and so knows only silence, is then as
/// one that has played on. `values` is as for `tail`.
pub fn rests_in_silence(
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Bool {
  guard hear_all(Silent, nodes, values) is Some((_, all_heard)) else {
    return false
  }
  // Where a signal is kept for later. What the output does not reach was never heard.
  nodes
  .iter()
  .all(node => {
    match node {
      Ago(input~, ..)
      | Delay(input~, ..)
      | Filter(input~, ..)
      | Comb(input~, ..)
      | SampleHold(input~, ..) => {
        let { end, rest, .. } = all_heard[input]
        end < never && rest == 0.0
      }
      _ => true
    }
  })
}

///|
/// How much longer than a fall by 75 dB it can take until a graph takes a signal for silence.
/// That is at -80 dB of full scale, and the fall can have started up to 30 dB above that.
const UNTIL_QUIET : Double = 1.5

///|
/// An upper bound of the seconds from the end of a note until a graph of `nodes` is finished,
/// as `CompiledGraph::is_voice_finished` says, but for a block. `None` if nothing says that
/// it ever is. A graph can be silent for long before: a shape can go on behind another one
/// that is over, and what it remembers has its time to be heard. `values` is as for `tail`.
pub fn finishes_after(
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Double? {
  guard hear_all(Silent, nodes, values) is Some((output, all_heard)) else {
    return None
  }
  let { end, rest, .. } = all_heard[output]
  guard rest == 0.0 else { return None }
  let mut over = end.max(0.0) * UNTIL_QUIET
  let mut remembered = 0.0
  for i, node in nodes {
    if node is (Shape(_) | Adsr(_)) {
      over = over.max(all_heard[i].end)
    }
    remembered += remembered_for(node)
  }
  if over < never {
    Some(over + remembered)
  } else {
    None
  }
}

///|
/// How many seconds later something that `node` keeps can be heard for the first time.
fn remembered_for(node : DspNode[Int32]) -> Double {
  match node {
    Ago(longest~, ..) => longest
    Comb(_) => 1.0 / @dsp.COMB_MIN_PITCH_HZ
    _ => 0.0
  }
}

///|
/// The seconds until the end of the output.
fn seconds_until(
  wanted : End,
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> Double? {
  guard hear_all(wanted, nodes, values) is Some((output, all_heard)) else {
    return None
  }
  let { end, rest, .. } = all_heard[output]
  if end < never && rest == 0.0 {
    Some(end.max(0.0))
  } else {
    None
  }
}

///|
/// The rules for both ends: which node is the output, and what is known of each that it
/// hears.
fn hear_all(
  wanted : End,
  nodes : Array[DspNode[Int32]],
  values : (Int32, NodeParam, Double) -> Array[Double],
) -> (Int32, FixedArray[Heard])? {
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
  // Until its turn comes, nothing is known of a node.
  let all_heard = FixedArray::make(nodes.length(), Heard::until(never))
  // Each `Ago` of a loop that is closed, in that order.
  let closed : Array[Int32] = []
  for i in order {
    let node = nodes[i]
    let values = (param, own) => values(i, param, own)
    // Those that are read now. What closes a loop reads its signal a turn later.
    let numbers = match node {
      Ago(time~, ..) if loops.closes[i] => [time]
      _ => node.inputs()
    }
    let inputs = numbers.map(input => all_heard[input])
    let latest = inputs
      .iter()
      .fold(init=0.0, (end, input) => end.max(input.end))
    let heard = (input : Int32) => {
      match wanted {
        Silent => all_heard[input]
        Forgotten => { ..all_heard[input], end: latest, }
      }
    }
    let signal = match node {
      ExternalInput(_) => Heard::until(0.0)
      Constant(value~) =>
        { ..Heard::until(0.0), rest: Float::from_double(value), }
      // It is what the score says now.
      Param(_) if wanted is Forgotten => Heard::until(0.0)
      // It depends on when it began to count.
      SampleHold(_) if wanted is Forgotten => Heard::until(never)
      // A time that moves too fast is reached in one fade after the other, which depends on
      // when the first of them began.
      Ago(time~, ..) if wanted is Forgotten && is_moved(nodes, time) =>
        Heard::until(never)
      Param(_) | Oscillator(_) | Noise(_) | Vibrato(_) | SamplePlayer(_) =>
        Heard::until(never)
      Adsr(release~, ..) => Heard::until(greatest(values(Release, release)))
      Shape(attack~, hold~, decay~, sustain~, release~, ends_with_note~) => {
        let decay = values(Decay, decay)
        let release = values(Release, release)
        let falls_to_0 = !never_ends(decay) &&
          values(Sustain, sustain).all(level => level == 0.0)
        if ends_with_note || !never_ends(release) || falls_to_0 {
          // Each part is at most once on its way out.
          Heard::until(
            longest(values(Attack, attack)) +
            longest(values(Hold, hold)) +
            longest(decay) +
            longest(release) +
            (if ends_with_note { @dsp.EDGE_SECONDS } else { 0.0 }),
          )
        } else {
          Heard::until(never)
        }
      }
      Filter(input~, cutoff~, q~, mode~) => {
        let resonances = values(Q, q)
        heard(input).then(
          loudest_pitch(mode, resonances),
          greatest(resonances.map(slowness)) *
          @dsp.FALL /
          turn_of(lowest(cutoff)),
        )
      }
      Delay(input~, delay_time~, feedback~, ..) => {
        let share = greatest(values(Feedback, feedback).map(x => x.abs()))
        let time = greatest(values(DelayTime, delay_time))
        heard(input).then(
          sum_of_turns(share),
          times(time, 1.0 + @dsp.turns(share)),
        )
      }
      Ago(input~, longest~, ..) =>
        if !loops.closes[i] {
          heard(input).then(1.0, longest)
        } else {
          {
            ..Heard::until(
              match wanted {
                Silent => -never
                Forgotten => latest
              },
            ),
            loops: Map([(i, (1.0, longest))]),
          }
        }
      Gain(input~, envelope~, amount~) => {
        let range = growth.range_of_param(i, Gain, amount)
        let amount = range.size()
        let { end, rest, .. } = heard(input)
        let signal = if range.least == range.most {
          let rest = rest * Float::from_double(range.least)
          // What is multiplied with 0 is silent, however long it goes on.
          let end = if amount == 0.0 { end.min(0.0) } else { end }
          { ..heard(input).then(amount, 0.0), end, rest, }
        } else {
          heard(input).then(amount, 0.0)
        }
        match envelope {
          Some(envelope) =>
            signal.times(
              times(ranges[input].size(), amount),
              heard(envelope),
              ranges[envelope].size(),
            )
          None => signal
        }
      }
      Mix(left~, right~) => heard(left).plus(heard(right))
      Calculate(left~, right~, calculation~) => {
        let (a, b) = (heard(left), heard(right))
        let rest = calculation.of(a.rest, b.rest)
        match calculation {
          Multiply => a.times(ranges[left].size(), b, ranges[right].size())
          Max | Min => a.beside(b, rest)
          Divide => {
            // A product with 1 over the divisor, which is never 0. Nothing says how much
            // louder that gets by a loop.
            let over = {
              ..b,
              rest: 1.0,
              loops: b.loops.map((_, loop_) => (never, loop_.1)),
            }
            let most = 1.0 / ranges[right].nearest().max(@dsp.LEAST_DIVISOR)
            { ..a.times(ranges[left].size(), over, most), rest, }
          }
        }
      }
      Waveshape(input~, curve~, amount~) => {
        let gain = match (wanted, curve) {
          // A difference that is as small as can be can become a step.
          (Forgotten, Crush) => never
          _ => curve.most_gain(ranges[amount].most)
        }
        heard(input).then(gain, 0.0)
      }
      Comb(input~, pitch~, decay~, ..) => {
        let dec = ranges[decay].most.min(@dsp.COMB_MAX_DECAY_S).max(0.0)
        let p = ranges[pitch].most.max(@dsp.COMB_MIN_PITCH_HZ)
        let share = @dsp.Comb::loop_gain(p, dec)
        // 75 dB fall is 1.25 * T60 (60 dB).
        heard(input).then(sum_of_turns(share), dec * 1.25)
      }
      // The last value is held until the next moment.
      SampleHold(input~, rate~) =>
        heard(input).then(1.0, 1.0 / lowest(rate).max(@dsp.MIN_HOLD_RATE_HZ))
      Output(input~) => heard(input)
      Clip(input~, ..) | Pan(input~, ..) | StereoMixDown(input~) =>
        heard(input).then(1.0, 0.0)
    }
    let signal = match wanted {
      Silent => signal
      Forgotten => signal.depending_on(inputs)
    }
    let mut signal = signal
    // This is outside of a loop that is closed, and hears it.
    for ago in closed {
      if nodes[ago] is Ago(input~, ..) {
        signal = signal.hearing(ago, all_heard[input])
      }
    }
    let closing = loops.closing.filter(ago => {
      nodes[ago] is Ago(input~, ..) && input == i
    })
    all_heard[i] = signal.closing(closing, growing)
    closed.append(closing[:])
  }
  Some((output, all_heard))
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

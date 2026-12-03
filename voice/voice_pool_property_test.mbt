///|
priv struct PoolGen {
  mut state : UInt32
}

///|
fn PoolGen::PoolGen(seed : Int32) -> PoolGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn PoolGen::next(self : PoolGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn PoolGen::between(self : PoolGen, low : Double, high : Double) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
fn pool_graph() -> @graph.AnalyzedGraph raise {
  @graph.AnalyzedGraph::analyze(
    @graph.GraphDocument::of([
      ("osc", @graph.DspNode::oscillator(Saw, 220.0)),
      (
        "filter",
        @graph.DspNode::biquad(
          input="osc",
          mode=LowPass,
          cutoff_hz=3000.0,
          q=0.9,
        ),
      ),
      (
        "env",
        @graph.DspNode::adsr(
          attack=0.0005,
          decay=0.001,
          sustain=0.6,
          release=0.002,
        ),
      ),
      ("shaped", @graph.DspNode::mul("filter", "env")),
      ("out", @graph.DspNode::output("shaped")),
    ]),
  )
}

///|
/// A voice whose note gates its envelope and sets its pitch and cutoff.
fn pool_template() -> @graph.BoundTemplate[@control.Control] raise {
  @graph.BoundTemplate::of(pool_graph(), [
    @graph.ControlBinding::graph(
      key=Note,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @graph.ControlBinding::graph(key=Lpf, node="filter", param=Cutoff),
    @graph.ControlBinding::gate(key=Note, node="env"),
  ])
}

///|
/// The same graph and targets, keyed so a lone graph can be driven directly:
/// 0 is the pitch, 1 the cutoff, 2 the gate.
fn lone_template() -> @graph.BoundTemplate[Int32] raise {
  @graph.BoundTemplate::of(pool_graph(), [
    @graph.ControlBinding::graph(
      key=0,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
    @graph.ControlBinding::graph(key=1, node="filter", param=Cutoff),
    @graph.ControlBinding::gate(key=2, node="env"),
  ])
}

///|
/// Random note-ons (some with an out-of-range cutoff), note-offs of current
/// and stale handles, and blocks. Each accepted note lands on the slot the
/// stealing rule picks; the pool sounds as the sum, in slot order, of lone
/// graphs that got the same writes, panned to the centre; a rejected note
/// changes nothing.
fn pool_matches_lone_graphs(seed : Int32) -> Bool raise {
  let gen = PoolGen(seed)
  let ctx = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=64)
  let voices = 1 + gen.next(4)
  let pool = @voice.BoundVoicePool(pool_template(), ctx, max_voices=voices)
  let lone = lone_template()
  // Per slot: its lone graph, its newest handle and when that note began.
  let graphs : Array[@graph.Dsp[Int32]?] = Array::make(voices, None)
  let handles : Array[@voice.VoiceHandle?] = Array::make(voices, None)
  let orders = Array::make(voices, 0)
  let issued : Array[@voice.VoiceHandle] = []
  let mut order = 0
  let handle = Ref(@voice.VoiceHandle::from_parts(slot=-1, generation=-1))
  let left = @dsp.AudioBuffer::filled(64)
  let right = @dsp.AudioBuffer::filled(64)
  let out = @dsp.AudioBuffer::filled(64)
  let centre_left = @dsp.pan_left_gain(0.0)
  let centre_right = @dsp.pan_right_gain(0.0)
  for _ in 0..<(4 + gen.next(30)) {
    match gen.next(5) {
      0 | 1 => {
        let note = gen.between(40.0, 80.0)
        let cutoff = match gen.next(6) {
          0 => 30000.0
          1 => -5.0
          _ => gen.between(200.0, 8000.0)
        }
        let with_cutoff = gen.next(4) != 0
        let controls = Map::from_array(
          if with_cutoff {
            [(@control.Control::Note, note), (Lpf, cutoff)]
          } else {
            [(@control.Control::Note, note)]
          },
        )
        // Every slot's state before the note: the stealing rule picks the
        // first idle slot, else the oldest releasing voice, else the oldest.
        let states = Array::makei(voices, slot => {
          match handles[slot] {
            None => @voice.VoiceState::Idle
            Some(h) => pool.voice_state(h)
          }
        })
        let pick = (wanted : @voice.VoiceState) => {
          let mut best = -1
          for slot in 0..<voices {
            if states[slot] == wanted &&
              (best < 0 || orders[slot] < orders[best]) {
              best = slot
            }
          }
          best
        }
        let mut expected = -1
        for slot in 0..<voices {
          if expected < 0 && states[slot] == Idle {
            expected = slot
          }
        }
        if expected < 0 {
          expected = pick(Releasing)
        }
        if expected < 0 {
          expected = pick(Active)
        }
        let before = handle.val
        let result = pool.note_on(controls, handle)
        if with_cutoff && !(cutoff > 0.0 && cutoff < 24000.0) {
          guard result is Some(Graph) &&
            pool.last_rejection()
            is Some(Graph(InvalidParamValue(Lpf, "filter", Cutoff, got))) &&
            got == cutoff &&
            handle.val == before else {
            return false
          }
          continue
        }
        guard result is None else { return false }
        let slot = handle.val.slot()
        guard slot == expected else { return false }
        let graph = @graph.Dsp::compile(lone, ctx)
        guard graph.set(0, note) is None &&
          (!with_cutoff || graph.set(1, cutoff) is None) &&
          graph.set(2, 1.0) is None else {
          return false
        }
        graphs[slot] = Some(graph)
        handles[slot] = Some(handle.val)
        orders[slot] = order
        order += 1
        issued.push(handle.val)
      }
      2 => {
        guard issued.length() > 0 else { continue }
        let target = issued[gen.next(issued.length())]
        let sounding = !(pool.voice_state(target) is Idle)
        match pool.note_off(target) {
          None => {
            guard sounding else { return false }
            guard graphs[target.slot()].unwrap().set(2, 0.0) is None else {
              return false
            }
          }
          Some(InvalidVoiceHandle) => if sounding { return false }
          Some(_) => return false
        }
      }
      _ => {
        left.fill(0.0)
        right.fill(0.0)
        pool.process(ctx, left, right)
        let expected_left = Array::make(64, 0.0)
        let expected_right = Array::make(64, 0.0)
        for slot in 0..<voices {
          guard graphs[slot] is Some(graph) else { continue }
          graph.process(ctx, out)
          for i in 0..<64 {
            expected_left[i] = expected_left[i] + out.get(i) * centre_left
            expected_right[i] = expected_right[i] + out.get(i) * centre_right
          }
        }
        for i in 0..<64 {
          guard left.get(i) == expected_left[i] &&
            right.get(i) == expected_right[i] else {
            return false
          }
        }
      }
    }
  }
  true
}

///|
test "prop: a voice pool sounds as lone graphs given the same writes, on the slots the stealing rule picks" {
  @qc.quick_check_fn(
    seed => pool_matches_lone_graphs(seed) catch { _ => false },
    max_success=300,
  )
}

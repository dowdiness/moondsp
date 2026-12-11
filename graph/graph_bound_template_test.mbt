///|
/// A live chain from "src" to "out" and dead nodes nothing reads, with the
/// parameters each node's kind can set and their authored values.
fn bound_document(
  gen : ChannelsGen,
) -> (
  @graph.Patch[Unit],
  Array[(String, Array[(@graph.NodeParam, Double)], Bool)],
) raise {
  let (source, source_params) : (@graph.Node, Array[(@graph.NodeParam, Double)]) = match
    gen.next(3) {
    0 => (@graph.Node::oscillator(Saw, 220.0), [(Frequency, 220.0)])
    1 =>
      (
        @graph.Node::adsr(attack=0.01, decay=0.02, sustain=0.6, release=0.03),
        [(Attack, 0.01), (Decay, 0.02), (Sustain, 0.6), (Release, 0.03)],
      )
    _ =>
      (
        @graph.Node::sample_player(
          number=1.0,
          pitch=62.0,
          speed=1.5,
          begin=0.1,
          end=0.8,
        ),
        [(Sample, 1.0), (Pitch, 62.0), (Speed, 1.5), (Begin, 0.1), (End, 0.8)],
      )
  }
  let entries = [("src", source)]
  let nodes = [("src", source_params, true)]
  let mut previous = "src"
  for index in 0..<(1 + gen.next(4)) {
    let name = "n\{index}"
    let (node, params) : (@graph.Node, Array[(@graph.NodeParam, Double)]) = match
      gen.next(4) {
      0 => (@graph.Node::gain(previous, 0.5), [(Gain, 0.5)])
      1 =>
        (
          @graph.Node::biquad(
            input=previous,
            mode=LowPass,
            cutoff_hz=900.0,
            q=0.7,
          ),
          [(Cutoff, 900.0), (Q, 0.7)],
        )
      2 =>
        (
          @graph.Node::delay(
            input=previous,
            max_delay=0.01,
            delay=0.002,
            feedback=0.3,
          ),
          [(Feedback, 0.3), (DelayTime, 0.002)],
        )
      _ => (@graph.Node::clip(previous, 0.9), [(Threshold, 0.9)])
    }
    entries.push((name, node))
    nodes.push((name, params, true))
    previous = name
  }
  for index in 0..<gen.next(3) {
    let name = "dead\{index}"
    if gen.next(2) == 0 {
      entries.push((name, @graph.Node::gain("src", 0.25)))
      nodes.push((name, [(Gain, 0.25)], false))
    } else {
      entries.push(
        (
          name,
          @graph.Node::adsr(attack=0.01, decay=0.02, sustain=0.6, release=0.03),
        ),
      )
      nodes.push(
        (
          name,
          [(Attack, 0.01), (Decay, 0.02), (Sustain, 0.6), (Release, 0.03)],
          false,
        ),
      )
    }
  }
  entries.push(("out", @graph.Node::output(previous)))
  nodes.push(("out", [], true))
  (@graph.Patch(entries), nodes)
}

///|
fn bound_template_matches_rules(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let (document, nodes) = bound_document(gen)
  let names = nodes.map(node => node.0)
  names.push("missing")
  // Each cell name, with the one range and initial value its bindings give.
  let cells : Array[(String, Double, Double, Double)] = [
    ("gain", 0.0, 1.0e300, 1.0),
    ("pan", -1.0, 1.0, 0.0),
    ("send", 0.0, 1.0, 0.0),
  ]
  let scales = [1.0, 0.5, -2.0, 1.5, 0.0, 0.0 / 0.0, 1.0 / 0.0]
  let bindings : Array[@graph.Binding[Int32]] = []
  let mut expected : @graph.PatchError? = None
  for _ in 0..<gen.next(7) {
    let key = gen.next(3)
    let kind = gen.next(5)
    let binding = if kind == 0 {
      let (name, min, max, default) = cells[gen.next(3)]
      if expected is None {
        if bindings
          .iter()
          .any(earlier => {
            earlier.key == key &&
            earlier.target is Value(name=n, ..) &&
            n == name
          }) {
          expected = Some(DuplicateValueBinding(bindings.length(), name))
        } else if bindings
          .iter()
          .any(earlier => earlier.key == key && earlier.target is Gate(_)) {
          expected = Some(MixedGateAndParamBinding(bindings.length()))
        }
      }
      @graph.Binding::value(key~, name~, min~, max~, default~)
    } else if kind == 1 {
      let node = names[gen.next(names.length())]
      if expected is None {
        expected = if bindings
          .iter()
          .any(earlier => {
            earlier.key == key && earlier.target is Gate(node=n) && n == node
          }) {
          Some(DuplicateGateBinding(bindings.length(), node))
        } else {
          match nodes.iter().find_first(entry => entry.0 == node) {
            None => Some(UnknownNode(bindings.length(), node))
            Some((_, params, _)) if !params.iter().any(p => p.0 is Attack) =>
              Some(InvalidGateNode(bindings.length(), node))
            Some((_, _, false)) => Some(OrphanBinding(bindings.length(), node))
            Some(_) =>
              if bindings
                .iter()
                .any(earlier => {
                  earlier.key == key && !(earlier.target is Gate(_))
                }) {
                Some(MixedGateAndParamBinding(bindings.length()))
              } else {
                None
              }
          }
        }
      }
      @graph.Binding::gate(key~, node~)
    } else {
      let node = names[gen.next(names.length())]
      let known = nodes.iter().find_first(entry => entry.0 == node)
      let param = match known {
        Some((_, params, _)) if params.length() > 0 && gen.next(4) != 0 =>
          params[gen.next(params.length())].0
        _ => all_graph_params[gen.next(all_graph_params.length())]
      }
      let scale = scales[gen.next(scales.length())]
      if expected is None {
        expected = if bindings
          .iter()
          .any(earlier => {
            earlier.key == key &&
            earlier.target is Param(node=n, param=p, ..) &&
            n == node &&
            p == param
          }) {
          Some(DuplicateParamBinding(bindings.length(), node, param))
        } else if scale == 0.0 || !@dsp.is_finite(scale) {
          Some(InvalidScale(bindings.length()))
        } else {
          match known {
            None => Some(UnknownNode(bindings.length(), node))
            Some((_, params, _)) if !params
              .iter()
              .any(entry => entry.0 == param) =>
              Some(InvalidParamForNode(bindings.length(), node, param))
            Some((_, _, false)) => Some(OrphanBinding(bindings.length(), node))
            Some(_) =>
              if bindings
                .iter()
                .any(earlier => earlier.key == key && earlier.target is Gate(_)) {
                Some(MixedGateAndParamBinding(bindings.length()))
              } else {
                None
              }
          }
        }
      }
      @graph.Binding::param(key~, node~, param~, scale~)
    }
    bindings.push(binding)
  }
  let graph = document
  let bound : Result[@graph.Patch[Int32], @graph.PatchError] = try
    graph.with_controls(bindings)
  catch {
    error => Err(error)
  } noraise {
    template => Ok(template)
  }
  match (bound, expected) {
    (Err(error), Some(wanted)) => error == wanted
    (Ok(template), None) => {
      let table = template.bindings().in_order()
      table.length() == bindings.length() &&
      bindings
      .iter()
      .zip(table.iter())
      .all(pair => {
        let (binding, (key, target)) = pair
        key == binding.key &&
        (match (binding.target, target) {
          (Param(node~, param~, ..), Param(live, ..)) =>
            live.node() == node && live.param() == param
          (Value(name=wanted, ..), Value(_, name~, ..)) => wanted == name
          (Gate(node~), Gate(live)) => live.node() == node
          _ => false
        })
      })
    }
    _ => false
  }
}

///|
test "prop: a bound template keeps every valid binding in order and rejects the first invalid one" {
  @qc.quick_check_fn(
    seed => bound_template_matches_rules(seed) catch { _ => false },
    max_success=500,
  )
}

///|
test "prop: a gain default exists exactly when its authored inverse replays the coefficient" {
  let ctx = channels_context()
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = ChannelsGen(seed)
    let sign = if gen.next(2) == 0 { -1.0 } else { 1.0 }
    let scale_sign = if gen.next(2) == 0 { -1.0 } else { 1.0 }
    let (unit, amount, scale) : (@graph.ControlUnit, Double, Double) = match
      gen.next(8) {
      0 => {
        let factor = sign * (1 << gen.next(25)).to_double()
        (MidiToHz, factor * (1.0 - 0x1.0p-25), factor * 0x1.0p-1024)
      }
      1 =>
        (
          Linear,
          sign * 3.4028235677973362e38,
          scale_sign * 3.5 * (1 << gen.next(24)).to_double(),
        )
      2 =>
        (
          Linear,
          sign * (1.0 - (1 + gen.next(15)).to_double() * 0x1.0p-29),
          scale_sign * 0x1.0p-1024,
        )
      3 => (Linear, sign * gen.between(1.0, 2.0), 0x1.0p-1074)
      4 => (MidiToHz, -sign, sign)
      5 => (MidiToHz, -0.0, sign)
      6 => (MidiToHz, sign * gen.between(20.0, 20000.0), sign * 2.5)
      _ => (Linear, sign * gen.between(0.1, 2.0), 3.5)
    }
    let doc = @graph.Patch([
      ("x", @graph.Node::constant(1.0)),
      ("amp", @graph.Node::gain("x", amount)),
      ("out", @graph.Node::output("amp")),
    ]) catch {
      _ => return false
    }
    let template = doc.with_controls([
      @graph.Binding::param(key=0, node="amp", param=Gain, scale~, unit~),
    ]) catch {
      _ => return false
    }
    let dsp = @graph.AudioPatch(template, ctx) catch { _ => return false }
    guard dsp.set(0, -20000.0) is Applied else { return false }
    let candidate = match unit {
      Linear => amount / scale
      MidiToHz => @dsp.hz_to_midi(amount / scale)
    }
    let expected = if candidate.is_finite() && dsp.set(0, candidate) is Applied {
      dsp.process()
      if dsp.left()[0].reinterpret_as_int() ==
        Float::from_double(amount).reinterpret_as_int() {
        Some(candidate.reinterpret_as_uint64())
      } else {
        None
      }
    } else {
      None
    }
    template.bindings().default_value(0).map(d => d.reinterpret_as_uint64()) ==
    expected
  })
}

///|
test "prop: constant and clip defaults replay an accepted value with the same signal bits" {
  let ctx = channels_context()
  @qc.quick_check_fn_error(fn(seed : Int32) raise {
    let gen = ChannelsGen(seed)
    let n = gen.between(1.0, 2.0)
    for param in [@graph.NodeParam::Value, Threshold] {
      let (value, scale, unit) : (Double, Double, @graph.ControlUnit) = match
        gen.next(4) {
        0 => (n, 0x1.0p-1074, Linear)
        1 => (n, -n, MidiToHz)
        2 if param is Value => (0x1.fffffffffffffp1023, n, MidiToHz)
        _ => (n, 1.5, Linear)
      }
      let doc = @graph.Patch([
        ("src", @graph.Node::constant(if param is Value { value } else { 3.0 })),
        (
          "cut",
          @graph.Node::clip("src", if param is Threshold { value } else { 2.0 }),
        ),
        ("out", @graph.Node::output("cut")),
      ])
      let template = doc.with_controls([
        @graph.Binding::param(
          key=0,
          node=if param is Value { "src" } else { "cut" },
          param~,
          scale~,
          unit~,
        ),
      ])
      let dsp = @graph.AudioPatch(template, ctx)
      let candidate = match unit {
        Linear => value / scale
        MidiToHz => @dsp.hz_to_midi(value / scale)
      }
      let replay = unit.convert(candidate) * scale
      let expected = if candidate.is_finite() &&
        dsp.set(0, candidate) is Applied &&
        Float::from_double(replay).reinterpret_as_int() ==
        Float::from_double(value).reinterpret_as_int() {
        Some(candidate)
      } else {
        None
      }
      assert_eq(template.bindings().default_value(0), expected)
    }
  })
}

///|
test "prop: a shared key takes only its primary default, but writes must satisfy both targets" {
  let ctx = channels_context()
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = ChannelsGen(seed)
    let amount = (2 + gen.next(32)).to_double()
    let initial = gen.between(0.0, 0.4)
    let writable = gen.between(0.6, 1.0)
    let doc = @graph.Patch([
      ("x", @graph.Node::constant(1.0)),
      ("amp", @graph.Node::gain("x", amount)),
      ("out", @graph.Node::output("amp")),
    ]) catch {
      _ => return false
    }
    let graph = doc
    let cell = @graph.Binding::value(
      key=0,
      name="range",
      min=0.0,
      max=1.0,
      default=initial,
    )
    for scale in [1.0, 0x1.0p-1074] {
      let gain = @graph.Binding::param(key=0, node="amp", param=Gain, scale~)
      for gain_first in [true, false] {
        let template = graph.with_controls(
          if gain_first {
            [gain, cell]
          } else {
            [cell, gain]
          },
        ) catch {
          _ => return false
        }
        let expected = if !gain_first {
          Some(initial)
        } else if scale == 1.0 {
          Some(amount)
        } else {
          None
        }
        guard template.bindings().default_value(0) == expected else {
          return false
        }
        let dsp = @graph.AudioPatch(template, ctx) catch { _ => return false }
        guard dsp.set(0, writable) is Applied else { return false }
        if gain_first && scale == 1.0 {
          guard dsp.set(0, amount) is InvalidValue else { return false }
        }
        dsp.process()
        guard dsp.left()[0] == Float::from_double(writable * scale) &&
          dsp.value(template.value("range").unwrap()) == writable else {
          return false
        }
      }
    }
    true
  })
}

///|
fn defaults_are_authored_values(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let (document, nodes) = bound_document(gen)
  let graph = document
  let scale = gen.between(0.5, 2.0)
  nodes
  .iter()
  .filter(entry => entry.2)
  .all(entry => {
    let (node, params, _) = entry
    params
    .iter()
    .all(authored => {
      let (param, value) = authored
      (try
        graph.with_controls([
          @graph.Binding::param(key=0, node~, param~, scale~),
        ])
      catch {
        _ => None
      } noraise {
        template => Some(template)
      })
      is Some(template) &&
      template.bindings().default_value(0) is Some(default) &&
      (default - value / scale).abs() <= 1.0e-12 * value.abs()
    })
  })
}

///|
test "prop: a binding's default is its target's authored value in score units" {
  @qc.quick_check_fn(
    seed => defaults_are_authored_values(seed) catch { _ => false },
    max_success=100,
  )
}

///|
test "prop: MidiToHz converts score values as @dsp.midi_to_hz" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let pitch = bits.to_double() / 1000.0
      @graph.ControlUnit::MidiToHz.convert(pitch) == @dsp.midi_to_hz(pitch)
    },
    max_success=1000,
  )
}

///|
test "prop: a MidiToHz binding's default is its frequency as @dsp.hz_to_midi" {
  @qc.quick_check_fn((bits : Int32) => {
    let gen = ChannelsGen(bits)
    let hz = gen.between(20.0, 20000.0)
    let scale = gen.between(0.5, 2.0)
    let document = @graph.Patch([
      ("osc", @graph.Node::oscillator(Sine, hz)),
      ("out", @graph.Node::output("osc")),
    ]) catch {
      _ => return false
    }
    let graph = document
    let template = graph.with_controls([
      @graph.Binding::param(
        key=0,
        node="osc",
        param=Frequency,
        unit=MidiToHz,
        scale~,
      ),
    ]) catch {
      _ => return false
    }
    template.bindings().default_value(0) == Some(@dsp.hz_to_midi(hz / scale))
  })
}

///|
test "a gate opens its envelope when eliminated nodes are positioned before it" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let document = (level : Array[(String, @graph.Node)]) => {
    let entries = level.copy()
    entries.append([
      (
        "env",
        @graph.Node::adsr(attack=0.001, decay=0.002, sustain=0.5, release=0.004),
      ),
      (
        "amp",
        @graph.Node::envelope_gain(input="level", envelope="env", level=1.0),
      ),
      ("out", @graph.Node::output("amp")),
    ])
    @graph.Patch(entries)
  }
  let reference = graph_rig(
    document([("level", @graph.Node::constant(0.25))]),
    false,
    ctx,
  )
  // Folding `level` eliminates `half` and `other`, which precede `env`.
  let folded = graph_rig(
    document([
      ("half", @graph.Node::constant(0.5)),
      ("other", @graph.Node::constant(0.5)),
      ("level", @graph.Node::mul("half", "other")),
    ]),
    false,
    ctx,
  )
  assert_true((reference.set)(Ctl::Gate("env"), 1.0) is Applied)
  assert_true((folded.set)(Ctl::Gate("env"), 1.0) is Applied)
  let block = (folded.block)()
  assert_true(block.iter().any(sample => sample != 0.0))
  assert_true(block == (reference.block)())
}

///|
// Test-local bridge fixture for the Mini/graph authoring contract. It avoids
// adding production routing behavior while pinning the expected boundary shape.
struct MiniGraphPreparedTemplate {
  name : String
  bindings : @moondsp.ControlBindingMap[@moondsp.Control]
  runtime : @moondsp.Dsp
}

///|
#derive(Debug, Eq)
enum MiniGraphBridgeError {
  MissingTemplate(String)
}

///|
fn prepared_bd_graph_template(
  ctx : @moondsp.DspContext,
) -> MiniGraphPreparedTemplate raise @moondsp.GraphDocumentError {
  let document = @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 110.0)),
    (
      "lpf",
      @moondsp.DspNode::biquad(
        input="osc",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=800.0,
        q=0.707,
      ),
    ),
    (
      "hpf",
      @moondsp.DspNode::biquad(
        input="lpf",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=20.0,
        q=0.707,
      ),
    ),
    ("amp", @moondsp.DspNode::gain("hpf", 0.2)),
    ("out", @moondsp.DspNode::output("amp")),
  ])
  let template = @moondsp.AnalyzedGraph::analyze(document)
  let bindings = @moondsp.BoundTemplate::of(template, [
      @moondsp.ControlBinding::graph(
        key=@moondsp.Control::Lpf,
        node="lpf",
        param=@moondsp.GraphParam::Cutoff,
      ),
      @moondsp.ControlBinding::graph(
        key=Hpf,
        node="hpf",
        param=@moondsp.GraphParam::Cutoff,
      ),
      @moondsp.ControlBinding::graph(
        key=Gain,
        node="amp",
        param=@moondsp.GraphParam::Amount,
      ),
    ])
    .unwrap()
    .bindings()
  let runtime = @moondsp.Dsp::compile(template, ctx).unwrap()
  { name: "bd", bindings, runtime, }
}

///|
fn find_prepared_template(
  registry : Array[MiniGraphPreparedTemplate],
  name : String,
) -> MiniGraphPreparedTemplate? {
  for entry in registry {
    if entry.name == name {
      break Some(entry)
    }
  } nobreak {
    None
  }
}

///|
fn first_mini_event(input : String) -> @score.ScoreEvent {
  let pat = @mini.parse(input).unwrap()
  let arc = @pattern.TimeSpan(
    @pattern.Rational::from_int(0),
    @pattern.Rational::from_int(1),
  )
  let events = pat.query(arc)
  events[0].value
}

///|
fn resolve_mini_graph_controls(
  event : @score.ScoreEvent,
  registry : Array[MiniGraphPreparedTemplate],
) -> Result[Array[@moondsp.GraphControl], MiniGraphBridgeError] {
  let template_name = match event.sound {
    Hit(drum) => drum.name()
    Note(instrument, ..) => instrument.name()
    Play(sample, ..) => sample.name()
  }
  let prepared = match find_prepared_template(registry, template_name) {
    Some(entry) => entry
    None => return Err(MiniGraphBridgeError::MissingTemplate(template_name))
  }
  let graph_controls : Map[@moondsp.Control, Double] = Map([])
  event.controls.each(fn(key, value) {
    match key {
      Pan => () // default scheduler side-effect, not a graph parameter
      _ => graph_controls[key] = value
    }
  })
  Ok(prepared.bindings.resolve_controls(key => graph_controls.get(key)))
}

///|
test "Mini graph boundary: sound selects template and controls resolve" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let bd = prepared_bd_graph_template(ctx)
  let event = first_mini_event(
    "s(\"bd\").lpf(1200).hpf(80).gain(0.5).pan(-0.25)",
  )
  let resolved = resolve_mini_graph_controls(event, [bd]).unwrap()

  @debug.assert_eq(resolved[0].node(), "lpf")
  @debug.assert_eq(resolved[0].param(), @moondsp.GraphParam::Cutoff)
  @debug.assert_eq(resolved[0].value(), 1200.0)
  @debug.assert_eq(resolved[1].node(), "hpf")
  @debug.assert_eq(resolved[1].param(), @moondsp.GraphParam::Cutoff)
  @debug.assert_eq(resolved[1].value(), 80.0)
  @debug.assert_eq(resolved[2].node(), "amp")
  @debug.assert_eq(resolved[2].param(), @moondsp.GraphParam::Amount)
  @debug.assert_eq(resolved[2].value(), 0.5)

  bd.runtime.apply_controls(resolved).unwrap()
  let output = @moondsp.AudioBuffer::filled(16)
  bd.runtime.process(ctx, output)
  assert_true(output.all(fn(sample) { @moondsp.is_finite(sample) }))
}

///|
test "Mini graph boundary: missing selected template is diagnostic" {
  let ctx = @moondsp.DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let bd = prepared_bd_graph_template(ctx)
  let event = first_mini_event("s(\"sd\").gain(0.5)")
  match resolve_mini_graph_controls(event, [bd]) {
    Err(MiniGraphBridgeError::MissingTemplate(name)) =>
      @debug.assert_eq(name, "sd")
    _ => fail("expected Mini sound selector to report missing graph template")
  }
}

///|
// Test-local bridge fixture for the Mini/graph authoring contract. It avoids
// adding production routing behavior while pinning the expected boundary shape.
struct MiniGraphPreparedTemplate {
  name : String
  template : @moondsp.BoundTemplate[@moondsp.Control]
  runtime : @moondsp.Dsp[@moondsp.Control]
}

///|
#derive(Debug, Eq)
enum MiniGraphBridgeError {
  MissingTemplate(String)
}

///|
fn prepared_bd_graph_template(
  ctx : @moondsp.DspContext,
) -> MiniGraphPreparedTemplate raise {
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
  let template = @moondsp.BoundTemplate::of(template, [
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
  let runtime = @moondsp.Dsp::compile(template, ctx)
  { name: "bd", template, runtime, }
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
/// The event's controls the selected template binds, in binding order; pan
/// stays a scheduler side-effect because the template does not bind it.
fn resolve_mini_graph_controls(
  event : @score.ScoreEvent,
  registry : Array[MiniGraphPreparedTemplate],
) -> Result[Array[(@moondsp.Control, Double)], MiniGraphBridgeError] {
  let template_name = match event.sound {
    Hit(drum) => drum.name()
    Note(instrument, ..) => instrument.name()
    Play(sample, ..) => sample.name()
  }
  let prepared = match find_prepared_template(registry, template_name) {
    Some(entry) => entry
    None => return Err(MiniGraphBridgeError::MissingTemplate(template_name))
  }
  let controls = []
  for key in prepared.template.bindings().keys() {
    if event.controls.get(key) is Some(value) {
      controls.push((key, value))
    }
  }
  Ok(controls)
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

  @debug.assert_eq(resolved, [
    (@moondsp.Control::Lpf, 1200.0),
    (Hpf, 80.0),
    (Gain, 0.5),
  ])
  assert_true(
    bd.runtime.set_all(staged(key => bd.runtime.slot(key), resolved)) is None,
  )
  let output = @moondsp.AudioBuffer::filled(16)
  bd.runtime.process(ctx, [output])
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

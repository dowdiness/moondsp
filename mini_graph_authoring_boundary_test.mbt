///|
// Test-local bridge fixture for the Mini/graph authoring contract. It avoids
// adding production routing behavior while pinning the expected boundary shape.
struct MiniGraphPreparedTemplate {
  name : String
  template : @moondsp.Patch[@moondsp.Control]
  runtime : @moondsp.PatchRuntime[@moondsp.Control]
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
  let template : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build(p => {
    p
    .oscillator(p.constant(110.0), waveform=Sine)
    .biquad(
      mode=@moondsp.BiquadMode::LowPass,
      cutoff_hz=800.0,
      q=0.707,
      cutoff_bind=@moondsp.ParamBind(LowpassCutoff),
    )
    .biquad(
      mode=@moondsp.BiquadMode::HighPass,
      cutoff_hz=20.0,
      q=0.707,
      cutoff_bind=@moondsp.ParamBind(HighpassCutoff),
    )
    .gain(0.2, bind=@moondsp.ParamBind(Gain))
  })
  let runtime = @moondsp.PatchRuntime(template, ctx)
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
fn first_mini_event(input : String) -> @score.ScoreEvent raise {
  let pat = @mini.parse(input)
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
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
    (@moondsp.Control::LowpassCutoff, 1200.0),
    (HighpassCutoff, 80.0),
    (Gain, 0.5),
  ])
  assert_true(
    bd.runtime.apply(
      staged(
        key => bd.runtime.control(key),
        key => bd.runtime.gate_control(key),
        resolved,
      ),
    )
    is Applied,
  )
  bd.runtime.process()
  assert_true(bd.runtime.output().left().all(fn(sample) { sample.is_finite() }))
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

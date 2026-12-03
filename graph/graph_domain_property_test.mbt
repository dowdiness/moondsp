///|
/// Whether `value` is in `param`'s domain for a node whose maximum delay is
/// 0.01 s, at 48 kHz; `rate_free` drops the rate-dependent bound.
fn in_domain(
  param : @graph.GraphParam,
  value : Double,
  rate_free : Bool,
) -> Bool {
  let finite = @dsp.is_finite(value)
  match param {
    Attack | Decay | Release => finite && value >= 0.0
    Sustain => value >= 0.0 && value <= 1.0
    Threshold | Q => finite && value > 0.0
    Cutoff => finite && value > 0.0 && (rate_free || value < 24000.0)
    Feedback => value >= -0.99 && value <= 0.99
    DelayTime => value >= 0.0 && value <= 0.01
    _ => finite
  }
}

///|
/// Every edge value, and one drawn from inside the case's range.
fn domain_values(
  gen : ChannelsGen,
  low : Double,
  high : Double,
) -> Array[Double] {
  [
    0.0,
    -1.0e-9,
    -0.5,
    1.0,
    1.5,
    0.99,
    -0.99,
    0.01,
    0.0100001,
    30000.0,
    24000.0,
    1.0e308,
    0.0 / 0.0,
    1.0 / 0.0,
    -1.0 / 0.0,
    gen.between(low, high),
  ]
}

///|
/// Each settable (param, value) pair of `case` to try.
fn domain_pairs(
  gen : ChannelsGen,
  case : ParamCase,
) -> Array[(@graph.GraphParam, Double)] {
  case.params
  .iter()
  .flat_map(entry => {
    domain_values(gen, entry.1, entry.2).iter().map(value => (entry.0, value))
  })
  .collect()
}

///|
fn same_value(a : Double, b : Double) -> Bool {
  a == b || (a.is_nan() && b.is_nan())
}

///|
fn authoring_parses_domains(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  for case in param_cases() {
    for pair in domain_pairs(gen, case) {
      let (param, value) = pair
      let document = @graph.GraphDocument::of([
        ("src", @graph.DspNode::oscillator(Saw, 330.0)),
        ("wide", @graph.DspNode::pan("src", 0.3)),
        (
          "node",
          (case.make)(p => {
            if p == param {
              value
            } else {
              param_default(case, p)
            }
          }),
        ),
        ("out", @graph.DspNode::output("node")),
      ]) catch {
        InvalidParamValue(node, rejected, got) => {
          guard node == "node" &&
            rejected == param &&
            same_value(got, value) &&
            !in_domain(param, value, true) else {
            return false
          }
          continue
        }
        _ => return false
      }
      guard in_domain(param, value, true) else { return false }
      let bound = unbound(@graph.AnalyzedGraph::analyze(document))
      let compiled = if case.stereo {
        try @graph.StereoDsp::compile(bound, ctx) catch {
          error => Err(error)
        } noraise {
          _ => Ok(())
        }
      } else {
        try @graph.Dsp::compile(bound, ctx) catch {
          error => Err(error)
        } noraise {
          _ => Ok(())
        }
      }
      let accepted = match compiled {
        Ok(_) => true
        Err(InvalidParamValue(node, kind, rejected, got)) => {
          guard node == "node" &&
            kind == case.kind &&
            rejected == param &&
            same_value(got, value) else {
            return false
          }
          false
        }
        Err(_) => return false
      }
      guard accepted == in_domain(param, value, false) else { return false }
    }
  }
  true
}

///|
test "prop: a document takes a value only inside its parameter's domain" {
  @qc.quick_check_fn(
    seed => authoring_parses_domains(seed) catch { _ => false },
    max_success=10,
  )
}

///|
fn setting_parses_domains(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  for case in param_cases() {
    for pair in domain_pairs(gen, case) {
      let (param, value) = pair
      let through_control = gen.next(2) == 0
      let untouched = param_rig(case, p => param_default(case, p), false, ctx)
      let tried = param_rig(
        case,
        p => param_default(case, p),
        through_control,
        ctx,
      )
      match (tried.set)(param, value) {
        None => if !in_domain(param, value, false) { return false }
        Some(InvalidParamValue) => {
          guard (tried.last_rejection)()
            is Some(InvalidParamValue(_, node, rejected, got, ..)) &&
            node == "node" &&
            rejected == param &&
            same_value(got, value) &&
            !in_domain(param, value, false) &&
            param_runs(tried, case.gated) == param_runs(untouched, case.gated) else {
            return false
          }
        }
        Some(_) => return false
      }
    }
  }
  true
}

///|
test "prop: a running graph takes a value only inside its parameter's domain and is unchanged otherwise" {
  @qc.quick_check_fn(
    seed => setting_parses_domains(seed) catch { _ => false },
    max_success=10,
  )
}

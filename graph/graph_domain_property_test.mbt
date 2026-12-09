///|
/// Whether `value` is in `param`'s domain for a node whose maximum delay is
/// `max_delay`, at 48 kHz; `rate_free` drops the rate-dependent bound.
fn in_domain(
  param : @graph.GraphParam,
  value : Double,
  rate_free : Bool,
  max_delay : Double,
) -> Bool {
  let finite = @dsp.is_finite(value)
  match param {
    Attack | Decay | Release => finite && value >= 0.0
    Sustain => value >= 0.0 && value <= 1.0
    Amount => value.abs() < 340282356779733661637539395458142568448.0
    Threshold =>
      value > @math.pow(2.0, -150.0) &&
      value < 340282356779733661637539395458142568448.0
    Q => finite && value > 0.0 && @dsp.is_finite(1.0 / value)
    Number => value >= 0.0 && value <= 2147483647.0 && value == value.floor()
    Begin | End => value >= 0.0 && value <= 1.0
    Cutoff => finite && value > 0.0 && (rate_free || value < 24000.0)
    Feedback => value >= -0.99 && value <= 0.99
    Position => value >= -1.0 && value <= 1.0
    DelayTime =>
      @dsp.is_finite(max_delay) &&
      max_delay > 0.0 &&
      value >= 0.0 &&
      value <= max_delay
    _ => finite
  }
}

///|
/// Every edge value, the ends of the case's range and just past each end,
/// and one drawn from inside it.
fn domain_values(
  gen : ChannelsGen,
  low : Double,
  high : Double,
) -> Array[Double] {
  [
    0.0,
    -0.0,
    -1.0e-9,
    -0.5,
    1.0,
    1.5,
    0.99,
    -0.99,
    0.995,
    -0.995,
    0.01,
    0.0100001,
    30000.0,
    24000.0,
    1.0e308,
    0.0 / 0.0,
    1.0 / 0.0,
    -1.0 / 0.0,
    5.0e-324,
    1.0e-308,
    2147483647.0,
    2147483648.0,
    low,
    high,
    low - (low.abs() * 0.000001 + 1.0e-9),
    high * 1.000001 + 1.0e-9,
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
/// Every case, and mono and stereo delays of a random maximum delay, zero
/// when `zero_delay`.
fn domain_cases(gen : ChannelsGen, zero_delay : Bool) -> Array[ParamCase] {
  let max_delay = if zero_delay && gen.next(2) == 0 {
    0.0
  } else {
    gen.between(0.0001, 0.02)
  }
  let cases = param_cases()
  cases.push(delay_case("src", false, max_delay))
  cases.push(delay_case("wide", true, max_delay))
  cases
}

///|
/// The first of `case`'s parameters whose `value` is outside its domain.
fn first_outside(
  case : ParamCase,
  value : (@graph.GraphParam) -> Double,
  rate_free : Bool,
) -> @graph.GraphParam? {
  let max_delay = case_max_delay(case)
  case.params
  .iter()
  .find_first(entry => !in_domain(entry.0, value(entry.0), rate_free, max_delay))
  .map(entry => entry.0)
}

///|
fn same_value(a : Double, b : Double) -> Bool {
  a == b || (a.is_nan() && b.is_nan())
}

///|
fn authoring_parses_domains(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ctx = param_context()
  for case in domain_cases(gen, true) {
    for pair in domain_pairs(gen, case) {
      let (param, value) = pair
      let authored = authored_with(case, param, value)
      let place = ParamPlace::random(gen)
      let document = param_document(case, place, authored) catch {
        InvalidParamValue(node, rejected, got) => {
          guard node == "node" &&
            first_outside(case, authored, true) is Some(wanted) &&
            rejected == wanted &&
            same_value(got, authored(wanted)) else {
            return false
          }
          continue
        }
        _ => return false
      }
      guard first_outside(case, authored, true) is None else { return false }
      let bound = unbound(@graph.AnalyzedGraph::analyze(document))
      let compiled = try
        @graph.Dsp::compile(
          bound,
          ctx,
          channels=rig_channels(param_stereo(case, place)),
        )
      catch {
        error => Err(error)
      } noraise {
        _ => Ok(())
      }
      let wanted = first_outside(case, authored, false)
      guard (match (compiled, wanted) {
        (Ok(_), None) => true
        (Err(InvalidParamValue(node, kind, rejected, got)), Some(wanted)) =>
          node == "node" &&
          kind == case.kind &&
          rejected == wanted &&
          same_value(got, authored(wanted))
        _ => false
      }) else {
        return false
      }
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
  for case in domain_cases(gen, false) {
    let max_delay = case_max_delay(case)
    let defaults = p => param_default(case, p)
    for pair in domain_pairs(gen, case) {
      let (param, value) = pair
      let place = ParamPlace::random(gen)
      let through_control = gen.next(2) == 0
      let untouched = param_rig(case, place, defaults, false, false, ctx)
      let tried = param_rig(
        case,
        place,
        defaults,
        through_control,
        gen.next(2) == 0,
        ctx,
      )
      let inside = in_domain(param, value, false, max_delay)
      match (tried.set)(param, value) {
        None => if !inside { return false }
        Some(InvalidParamValue) => {
          guard (tried.last_rejection)()
            is Some(InvalidParamValue(_, node, rejected, got, ..)) &&
            node == "node" &&
            rejected == param &&
            same_value(got, value) &&
            !inside &&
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

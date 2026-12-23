///|
priv suberror EditWireError {
  InvalidEdit(String)
}

///|
/// This module is a main-thread adapter; the Mini owner retains all identities.
#export_name("create_draft")
pub fn create_draft(
  text : String,
  catalog : @sound.Catalog,
  on_created : (@mini.Draft) -> Unit,
  on_error : (String) -> Unit,
) -> Unit {
  let draft = @mini.Draft(text, catalog~) catch {
    error => {
      on_error("\{Repr(error)}")
      return
    }
  }
  on_created(draft)
}

///|
fn warning_json(warning : @mini.SourceWarning) -> Json {
  { "at": Json(warning.at()), "message": Json(warning.message()) }
}

///|
fn state_json(state : @mini.DraftState) -> Json {
  let problem : Json = match state.diagnostic() {
    Some(diagnostic) => problem_json(diagnostic.problem())
    None => Json::null()
  }
  {
    "text": Json(state.text()),
    "version": Json(state.version()),
    "problem": problem,
    "warnings": Json::array(state.warnings().map(warning_json)),
  }
}

///|
fn problem_json(problem : @mini.SourceProblem) -> Json {
  let message = Json(problem.message())
  match problem {
    Mistake(at, _) => { "kind": "mistake", "at": Json(at), "message": message }
    OverLimit(_) => { "kind": "over-limit", "message": message }
    Internal(_) => { "kind": "internal", "message": message }
  }
}

///|
#export_name("draft_state")
pub fn draft_state(draft : @mini.Draft) -> String {
  state_json(draft.state()).stringify()
}

///|
/// Buckets per signal curve, about one per pixel of the editor's graph.
const SIGNAL_GRAPH_BUCKETS : Int32 = 48

///|
/// Return either a complete set of signal graphs or one diagnostic.
/// Times are in cycles. A null bucket means a valid gap in a curve.
#export_name("draft_signals")
pub fn draft_signals(draft : @mini.Draft) -> String {
  let value = (value : @control.ControlValue) => {
    match value.get() {
      Some(number) => Json::number(number)
      None => Json::null()
    }
  }
  let preview = draft.signal_graphs(buckets=SIGNAL_GRAPH_BUCKETS) catch {
    error => {
      let failure : Json = { "ok": false, "message": Json(error.message()) }
      return failure.stringify()
    }
  }
  let graphs = preview.map(graph => {
    let json : Json = {
      "from": Json::number(graph.range().start().to_double()),
      "to": Json::number(graph.range().end().to_double()),
      "window": Json::number(graph.window().to_double()),
      "song": Json::boolean(graph.is_song()),
      "curves": Json::array(
        graph
        .curves()
        .map(curve => {
          let json : Json = {
            "lows": Json::array(curve.lows().map(value)),
            "highs": Json::array(curve.highs().map(value)),
            "spans": Json::array(
              curve
              .spans()
              .map(span => {
                Json::array([
                  Json::number(span.begin.to_double()),
                  Json::number(span.end_.to_double()),
                ])
              }),
            ),
            "first": value(curve.first()),
            "last": value(curve.last()),
          }
          json
        }),
      ),
    }
    json
  })
  let result : Json = { "ok": true, "graphs": Json::array(graphs) }
  result.stringify()
}

///|
fn edit_offset(value : Json) -> Int32 raise EditWireError {
  guard value is Number(number, ..) && number >= 0.0 && number <= 2147483647.0 else {
    raise InvalidEdit("invalid UTF-16 edit offset")
  }
  let offset = number.to_int()
  guard offset.to_double() == number else {
    raise InvalidEdit("edit offsets must be integers")
  }
  offset
}

///|
fn decode_transaction(
  draft : @mini.Draft,
  wire : String,
) -> @mini.EditTransaction raise EditWireError {
  let json = @json.parse(wire) catch {
    _ => raise InvalidEdit("invalid edit transaction JSON")
  }
  guard json is Object(fields) &&
    fields.length() == 2 &&
    fields.get("base") is Some(base) &&
    fields.get("edits") is Some(Array(edits)) else {
    raise InvalidEdit("invalid edit transaction")
  }
  let version = draft.state().version()
  guard base == Json(version) else { raise InvalidEdit("stale draft version") }
  let decoded = edits.map(edit => {
    guard edit is Object(fields) &&
      fields.length() == 3 &&
      fields.get("from") is Some(from) &&
      fields.get("to") is Some(to) &&
      fields.get("inserted") is Some(String(inserted)) else {
      raise InvalidEdit("invalid edit")
    }
    @mini.TextEdit::TextEdit(
      from=edit_offset(from),
      to=edit_offset(to),
      inserted~,
    )
  })
  @mini.EditTransaction::EditTransaction(base=version, edits=decoded)
}

///|
/// Reject before touching the owner on malformed or stale transactions.
#export_name("edit_draft")
pub fn edit_draft(draft : @mini.Draft, transaction : String) -> String {
  let result : Json = try {
    let transaction = decode_transaction(draft, transaction)
    match draft.edit(transaction) {
      Ok(state) => { "ok": true, "state": state_json(state) }
      Err(error) => { "ok": false, "message": Json("\{Repr(error)}") }
    }
  } catch {
    InvalidEdit(message) => { "ok": false, "message": Json(message) }
  }
  result.stringify()
}

///|
#export_name("prepare_playback")
pub fn prepare_playback(draft : @mini.Draft) -> String {
  let result : Json = match draft.prepare_playback() {
    Ok(input) => { "ok": true, "input": Json(input.encode_wire()) }
    Err(diagnostic) =>
      { "ok": false, "message": Json(diagnostic.problem().to_string()) }
  }
  result.stringify()
}

///|
/// The window a player rendering blocks of `block_size` frames at
/// `sample_rate` queries over, or why no player can run that format.
#export_name("player_query_window")
pub fn player_query_window(
  sample_rate : Double,
  block_size : Int32,
  on_window : (@pattern.QueryWindow) -> Unit,
  on_unsupported : (String) -> Unit,
) -> Unit {
  try
    @scheduler.max_query_window_for(
      sample_rate=@transport.SampleRate(sample_rate),
      frames=@transport.BlockFrames(block_size),
    )
  catch {
    _ =>
      on_unsupported(
        "the player cannot run \{block_size}-frame blocks at \{sample_rate} Hz",
      )
  } noraise {
    window => on_window(window)
  }
}

///|
/// From now on the Draft also reports what a player querying over `window`
/// would refuse.
#export_name("check_draft_within")
pub fn check_draft_within(
  draft : @mini.Draft,
  window : @pattern.QueryWindow,
) -> String {
  ignore(draft.check_playback_within(window))
  state_json(draft.state()).stringify()
}

///|
fn projection_atom_index(
  nodes : Array[Json],
  start : Int32,
  end_ : Int32,
) -> Int32? {
  for index, node in nodes {
    if node is Object(fields) &&
      fields.get("kind") == Some(Json("atom")) &&
      fields.get("from") == Some(Json(start)) &&
      fields.get("baseTo") == Some(Json(end_)) {
      return Some(index)
    }
  }
  None
}

///|
fn notation_projection_is_rest(nodes : Array[Json], index : Int32) -> Bool {
  match nodes.get(index) {
    Some(Object(fields)) =>
      fields.get("kind") == Some(Json("atom")) &&
      fields.get("value") == Some(Json("~"))
    _ => false
  }
}

///|
fn notation_projection_rest_source(
  content : String,
  nodes : Array[Json],
) -> String raise EditWireError {
  let output = StringBuilder()
  let mut cursor = 0
  for index, node in nodes {
    if notation_projection_is_rest(nodes, index) {
      guard node is Object(fields) &&
        fields.get("from") is Some(Number(from, ..)) &&
        fields.get("baseTo") is Some(Number(to, ..)) else {
        raise InvalidEdit("notation rest has an invalid source span")
      }
      let start = from.to_int()
      let end_ = to.to_int()
      guard start >= cursor && end_ == start + 1 && end_ <= content.length() else {
        raise InvalidEdit("notation rest does not have a one-unit source core")
      }
      output.write_view(content[cursor:start])
      output.write_string("0")
      cursor = end_
    }
  }
  output.write_view(content[cursor:])
  output.to_string()
}

///|
fn notation_projection_events(
  draft : @mini.Draft,
  compiled : @mini.CompiledMaterial[@pattern.EventOrigin],
  span : Int32,
  content_start : Int32,
  content_length : Int32,
  nodes : Array[Json],
  rests_only : Bool,
) -> Array[Json] raise EditWireError {
  match compiled {
    Pattern(snapshot) => {
      let arc = @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(span),
      )
      let queried = snapshot.query(arc) catch {
        TimeOverflow =>
          raise InvalidEdit("notation projection exceeds the exact time range")
      }
      guard queried.length() <= 256 else {
        raise InvalidEdit("notation projection exceeds 256 emitted events")
      }
      let projected : Array[Json] = []
      let span_end = span.to_double()
      for source_event in queried {
        let event = source_event.event()
        guard event.whole is Some(whole) else {
          raise InvalidEdit("compiled event has no source time span")
        }
        let start = whole.begin.to_double()
        if start >= 0.0 && start < span_end {
          let atom_span = match draft.locate_origin(source_event.origin()) {
            @mini.OriginLocation::Located(range, _) => range
            @mini.OriginLocation::Unavailable(_) =>
              raise InvalidEdit("compiled event source origin is unavailable")
          }
          guard atom_span.start() >= content_start &&
            atom_span.end() <= content_start + content_length else {
            raise InvalidEdit(
              "compiled event origin is outside notation content",
            )
          }
          let node = match
            projection_atom_index(
              nodes,
              atom_span.start() - content_start,
              atom_span.end() - content_start,
            ) {
            Some(index) => index
            None =>
              raise InvalidEdit("compiled event does not map to a source atom")
          }
          if !rests_only || notation_projection_is_rest(nodes, node) {
            let pitch : Json = match event.value.sound {
              Note(instrument, ..) if !instrument.is_pitched() => Json::null()
              Note(_, pitch~) | Play(_, pitch~) if !rests_only => Json(pitch)
              Note(_, ..) | Play(_, ..) => Json::null()
            }
            projected.push({
              "node": Json(node),
              "start": Json(start),
              "end": Json(whole.end_.to_double()),
              "pitch": pitch,
            })
          }
        }
      }
      projected
    }
    Song(_, _) => raise InvalidEdit("notation did not compile to a pattern")
  }
}

///|
fn notation_projection_compile_events(
  draft : @mini.Draft,
  span : Int32,
  content_start : Int32,
  content_length : Int32,
  nodes : Array[Json],
  rests_only : Bool,
) -> Array[Json] raise EditWireError {
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) => raise InvalidEdit(diagnostic.problem().to_string())
  }
  let compiled = input.lower() catch {
    problem => raise InvalidEdit(problem.to_string())
  }
  notation_projection_events(
    draft, compiled, span, content_start, content_length, nodes, rests_only,
  )
}

///|
fn notation_projection_temp_draft(
  source : String,
  catalog : @sound.Catalog,
) -> @mini.Draft raise EditWireError {
  @mini.Draft(source, catalog~) catch {
    error => raise InvalidEdit("\{Repr(error)}")
  }
}

///|
fn notation_projection_json(
  kind : String,
  content : String,
  catalog : @sound.Catalog,
) -> Json raise EditWireError {
  let source_prefix = if kind == "note" {
    "note(\""
  } else if kind == "drum" {
    "s(\""
  } else {
    "chord(\""
  }
  let content_start = source_prefix.length()
  let source = source_prefix + content + "\")"
  let source_projection = @mini.project_notation_nodes(kind, content, catalog~) catch {
    problem => raise InvalidEdit(problem.to_string())
  }
  guard source_projection is Object(projection_fields) &&
    projection_fields.get("roots") is Some(roots) &&
    projection_fields.get("nodes") is Some(Array(nodes)) &&
    projection_fields.get("span") is Some(Number(span_value, ..)) else {
    raise InvalidEdit("notation parser returned an invalid source projection")
  }
  guard span_value >= 1.0 && span_value <= 16.0 else {
    raise InvalidEdit("notation entry period exceeds 16 cycles")
  }
  let span = span_value.to_int()
  let draft = notation_projection_temp_draft(source, catalog)
  let events = notation_projection_compile_events(
    draft,
    span,
    content_start,
    content.length(),
    nodes,
    false,
  )
  let mut has_rests = false
  for index, _ in nodes {
    if notation_projection_is_rest(nodes, index) {
      has_rests = true
    }
    if has_rests {
      break
    }
  }
  let rests = if kind == "note" && has_rests {
    let rest_content = notation_projection_rest_source(content, nodes)
    // Sounding a rest changes what the query costs.
    let _ = @mini.project_notation_nodes("note", rest_content, catalog~) catch {
      problem => raise InvalidEdit(problem.to_string())
    }
    let rest_source = source_prefix + rest_content + "\")"
    let rest_draft = notation_projection_temp_draft(rest_source, catalog)
    let rest_result = notation_projection_compile_events(
      rest_draft,
      span,
      content_start,
      content.length(),
      nodes,
      true,
    )
    guard events.length() + rest_result.length() <= 256 else {
      raise InvalidEdit("notation projection exceeds 256 emitted events")
    }
    rest_result
  } else {
    []
  }
  {
    "error": Json::null(),
    "roots": roots,
    "nodes": Json::array(nodes),
    "events": Json::array(events),
    "rests": Json::array(rests),
    "span": Json(span_value),
  }
}

///|
/// Return a parser-backed source tree and events from exact compiled origins.
#export_name("project_notation")
pub fn project_notation(
  catalog : @sound.Catalog,
  kind : String,
  content : String,
) -> String {
  let result : Json = notation_projection_json(kind, content, catalog) catch {
    InvalidEdit(message) =>
      {
        "error": Json(message),
        "roots": Json::array([]),
        "nodes": Json::array([]),
        "events": Json::array([]),
        "rests": Json::array([]),
        "span": Json::number(1.0),
      }
  }
  result.stringify()
}

///|
fn onset_wire_integer(value : Json) -> Int64? {
  guard value is Number(number, ..) &&
    number >= 0.0 &&
    number <= 9007199254740991.0 else {
    return None
  }
  let integer = number.to_int64()
  if integer.to_double() == number {
    Some(integer)
  } else {
    None
  }
}

///|
fn source_range_json(range : @mini.SourceRange) -> Json {
  { "from": Json(range.start()), "to": Json(range.end()) }
}

///|
/// Resolve `[[epoch, serial], ...]` signal identities from playback against
/// the draft: `{ from, to }` while that exact signal is present, else null.
#export_name("locate_signals")
pub fn locate_signals(draft : @mini.Draft, wire : String) -> String {
  let decoded = @json.parse(wire) catch { _ => return "[]" }
  guard decoded is Array(rows) else { return "[]" }
  let lookup = draft.wire_lookup()
  let resolved = rows.map(row => {
    guard row is Array([epoch, serial]) &&
      onset_wire_integer(epoch) is Some(epoch) &&
      onset_wire_integer(serial) is Some(serial) &&
      lookup.locate_signal(epoch, serial) is Some(range) else {
      return Json::null()
    }
    let json : Json = {
      "from": Json::number(range.start().to_double()),
      "to": Json::number(range.end().to_double()),
    }
    json
  })
  Json::array(resolved).stringify()
}

///|
/// Resolve dispatched onset wire rows against the draft's exact identities.
/// Invalid or retired rows remain null and preserve their input position.
#export_name("locate_onsets")
pub fn locate_onsets(draft : @mini.Draft, wire : String) -> String {
  let decoded = @json.parse(wire) catch { _ => return "[]" }
  guard decoded is Array(rows) else { return "[]" }
  let lookup = draft.wire_lookup()
  let resolved : Array[Json] = []
  for row in rows {
    guard row is Array(fields) &&
      fields.length() >= 7 &&
      onset_wire_integer(fields[1]) is Some(epoch) &&
      onset_wire_integer(fields[2]) is Some(serial) &&
      onset_wire_integer(fields[3]) is Some(frame_serial) &&
      fields[4] is Number(local_start, ..) &&
      onset_wire_integer(fields[6]) is Some(binding_count) &&
      binding_count <= 32L &&
      fields.length() == 7 + binding_count.to_int() * 3 &&
      !local_start.is_nan() &&
      !local_start.is_inf() &&
      local_start >= -1.0 else {
      resolved.push(Json::null())
      continue
    }
    let path : Array[Int64] = []
    let mut valid = match fields[5] {
      Null => true
      Number(pitch, ..) => !pitch.is_nan() && !pitch.is_inf()
      _ => false
    }
    for index in 0..<(binding_count.to_int() * 3) {
      match onset_wire_integer(fields[7 + index]) {
        Some(value) => path.push(value)
        None => valid = false
      }
    }
    if !valid {
      resolved.push(Json::null())
      continue
    }
    match lookup.locate_origin(epoch, serial, path) {
      @mini.OriginLocation::Unavailable(_) => resolved.push(Json::null())
      @mini.OriginLocation::Located(atom, references) => {
        let notation : Json = if frame_serial == 0L || local_start < 0.0 {
          Json::null()
        } else {
          match lookup.locate_frame(epoch, frame_serial) {
            Some(range) =>
              {
                "from": Json(range.start()),
                "to": Json(range.end()),
                "start": Json(local_start),
                "pitch": fields[5],
              }
            None => Json::null()
          }
        }
        resolved.push({
          "from": Json(atom.start()),
          "to": Json(atom.end()),
          "references": Json::array(references.map(source_range_json)),
          "notation": notation,
        })
      }
    }
  }
  Json::array(resolved).stringify()
}

///|
/// Each control's nesting rule, keyed by its text name, as a JSON object:
/// `"multiply"` or `"override"` (ADR-0020 Decision 5). The editor reads this
/// instead of naming any control's rule itself.
#export_name("control_nesting")
pub fn control_nesting() -> String {
  let rules : Map[String, Json] = Map([])
  for control in @control.Control::all() {
    rules[control.name()] = Json(control.nesting().name())
  }
  Json::object(rules).stringify()
}

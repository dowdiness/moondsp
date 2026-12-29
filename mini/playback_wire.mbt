///|
/// Transport work is bounded separately from the 8192-code-unit source domain.
const PLAYBACK_WIRE_LIMIT : Int32 = 2097152

///|
priv suberror PlaybackWireError {
  InvalidWire(String)
}

///|
fn wire_integer(
  value : Json,
  minimum : Int64,
  maximum : Int64,
) -> Int64 raise PlaybackWireError {
  guard value is Number(number, ..) &&
    number >= minimum.to_double() &&
    number <= maximum.to_double() else {
    raise InvalidWire("invalid wire integer")
  }
  let integer = number.to_int64()
  guard integer.to_double() == number else {
    raise InvalidWire("wire integer must be exact")
  }
  integer
}

///|
fn draft_version_json(version : DraftVersion) -> Json {
  [Json(version.epoch.serial.to_double()), Json(version.revision.to_double())]
}

///|
/// Canonical transport value for correlating a draft submission with its receipt.
pub impl ToJson for DraftVersion with fn to_json(self) {
  draft_version_json(self)
}

///|
pub extend DraftVersion with ToJson::{to_json}

///|
fn decode_draft_version(value : Json) -> DraftVersion raise PlaybackWireError {
  guard value is Array([epoch, revision]) else {
    raise InvalidWire("invalid draft version")
  }
  let epoch = @identity.SourceEpoch::SourceEpoch(
    wire_integer(epoch, 1L, DRAFT_IDENTITY_MAX),
  ) catch {
    _ => raise InvalidWire("invalid source epoch")
  }
  DraftVersion(epoch, wire_integer(revision, 0L, DRAFT_IDENTITY_MAX))
}

///|
fn SourceMap::wire_json(self : SourceMap) -> Json {
  let atoms : Array[Json] = self
    .read_atoms()
    .collect()
    .map(atom => {
      [
        Json(atom.id.serial.to_double()),
        Json(atom.kind),
        Json(atom.span.start),
        Json(atom.span.end),
      ]
    })
  let literals : Array[Json] = self.literals.map(literal => {
    [
      Json(literal.id.serial.to_double()),
      Json(literal.kind),
      Json(literal.span.start),
      Json(literal.span.end),
    ]
  })
  let definitions : Array[Json] = self.definitions.map(definition => {
    [
      Json(definition.id.serial.to_double()),
      Json(definition.name),
      Json(definition.span.start),
      Json(definition.span.end),
      Json(definition.visible_after),
    ]
  })
  let references : Array[Json] = self.references.map(reference => {
    let (binding, target) : (Json, Json) = match reference.binding {
      Bound(binding, target) =>
        (Json(binding.serial.to_double()), Json(target.serial.to_double()))
      Unresolved(_) => (Json::null(), Json::null())
    }
    [
      Json(reference.id.serial.to_double()),
      Json(reference.name),
      Json(reference.span.start),
      Json(reference.span.end),
      binding,
      target,
    ]
  })
  {
    "epoch": Json(self.epoch.serial.to_double()),
    "atoms": Json(atoms),
    "literals": Json(literals),
    "definitions": Json(definitions),
    "references": Json(references),
  }
}

///|
/// Encode frozen text and witnesses together; never serialize closures or history.
pub fn PlaybackInput::encode_wire(self : PlaybackInput) -> String {
  let draft : Json = {
    "version": draft_version_json(self.at),
    "sourceMap": self.sources.wire_json(),
  }
  let wire : Json = { "schema": 2, "text": Json(self.input), "draft": draft }
  wire.stringify()
}

///|
fn wire_unique_serial(
  value : Json,
  seen : Map[Int64, Unit],
) -> Int64 raise PlaybackWireError {
  let serial = wire_integer(value, 1L, DRAFT_IDENTITY_MAX)
  guard !seen.contains(serial) else {
    raise InvalidWire("duplicate source identity")
  }
  seen[serial] = ()
  serial
}

///|
fn wire_span(
  start : Json,
  end_ : Json,
  input : String,
) -> MiniSpan raise PlaybackWireError {
  let start = wire_integer(start, 0L, input.length().to_int64()).to_int()
  let end_ = wire_integer(end_, 0L, input.length().to_int64()).to_int()
  guard start < end_ &&
    draft_utf16_boundary(input, start) &&
    draft_utf16_boundary(input, end_) else {
    raise InvalidWire("invalid source range")
  }
  { start, end: end_, }
}

///|
fn decode_source_map(
  value : Json,
  input : String,
  catalog : @palette.Catalog,
) -> SourceMap raise PlaybackWireError {
  guard value is Object(fields) &&
    fields.length() == 5 &&
    fields.get("epoch") is Some(epoch) &&
    fields.get("atoms") is Some(Array(atom_rows)) &&
    fields.get("literals") is Some(Array(literal_rows)) &&
    fields.get("definitions") is Some(Array(definition_rows)) &&
    fields.get("references") is Some(Array(reference_rows)) else {
    raise InvalidWire("invalid source map")
  }
  let epoch = @identity.SourceEpoch::SourceEpoch(
    wire_integer(epoch, 1L, DRAFT_IDENTITY_MAX),
  ) catch {
    _ => raise InvalidWire("invalid source epoch")
  }
  guard atom_rows.length() <= input.length() &&
    literal_rows.length() <= input.length() &&
    definition_rows.length() <= input.length() &&
    reference_rows.length() <= input.length() else {
    raise InvalidWire("source map exceeds source bounds")
  }
  let facts = recognize_mini_source(input, catalog~)
  guard facts.mode is Some(_) &&
    atom_rows.length() == facts.atoms.length() &&
    literal_rows.length() == facts.literals.length() &&
    definition_rows.length() == facts.definitions.length() &&
    reference_rows.length() == facts.references.length() else {
    raise InvalidWire("source map does not cover the submitted program")
  }
  let seen : Map[Int64, Unit] = Map([])
  let atoms : Array[LiveAtom] = []
  for index, row in atom_rows {
    guard row is Array([serial, String(kind), start, end_]) else {
      raise InvalidWire("invalid atom witness")
    }
    let serial = wire_unique_serial(serial, seen)
    let span = wire_span(start, end_, input)
    let fact = facts.atoms[index]
    guard kind == fact.kind &&
      span.start == fact.span.start &&
      span.end == fact.span.end else {
      raise InvalidWire("atom witness does not match parsed source")
    }
    let id = @identity.SourceAtomId::SourceAtomId(epoch, serial) catch {
      _ => raise InvalidWire("invalid atom identity")
    }
    atoms.push(LiveAtom(id, kind, span))
  }
  let literals : Array[LiveLiteral] = []
  for index, row in literal_rows {
    guard row is Array([serial, String(kind), start, end_]) else {
      raise InvalidWire("invalid literal witness")
    }
    let serial = wire_unique_serial(serial, seen)
    let span = wire_span(start, end_, input)
    let fact = facts.literals[index]
    guard kind == fact.kind &&
      span.start == fact.span.start &&
      span.end == fact.span.end else {
      raise InvalidWire("literal witness does not match parsed source")
    }
    let id = @identity.SourceFrameId::SourceFrameId(epoch, serial) catch {
      _ => raise InvalidWire("invalid source frame identity")
    }
    literals.push(LiveLiteral(id, kind, span))
  }
  let definitions : Array[LiveDefinition] = []
  for index, row in definition_rows {
    guard row is Array([serial, String(name), start, end_, visible_after]) else {
      raise InvalidWire("invalid definition witness")
    }
    let serial = wire_unique_serial(serial, seen)
    let span = wire_span(start, end_, input)
    let visible_after = wire_integer(
      visible_after,
      0L,
      input.length().to_int64(),
    ).to_int()
    let fact = facts.definitions[index]
    guard name == fact.name &&
      span.start == fact.span.start &&
      span.end == fact.span.end &&
      visible_after == fact.visible_after else {
      raise InvalidWire("definition witness does not match parsed source")
    }
    let id = @identity.DefinitionId::DefinitionId(epoch, serial) catch {
      _ => raise InvalidWire("invalid definition identity")
    }
    definitions.push(LiveDefinition(id, fact))
  }
  let references : Array[LiveReference] = []
  for index, row in reference_rows {
    guard row is Array([serial, String(name), start, end_, binding, target]) else {
      raise InvalidWire("invalid reference witness")
    }
    let serial = wire_unique_serial(serial, seen)
    let binding = wire_unique_serial(binding, seen)
    let target = wire_integer(target, 1L, DRAFT_IDENTITY_MAX)
    let span = wire_span(start, end_, input)
    let fact = facts.references[index]
    guard name == fact.name &&
      span.start == fact.span.start &&
      span.end == fact.span.end else {
      raise InvalidWire("reference witness does not match parsed source")
    }
    let definition = match
      unique_definition(
        definitions
        .iter()
        .filter(definition => {
          definition.name == name && definition.visible_after <= span.start
        }),
        fact.opaque_scope,
      ) {
      Ok(definition) => definition
      Err(_) => raise InvalidWire("reference target is not uniquely resolved")
    }
    guard definition.id.serial == target else {
      raise InvalidWire("reference binding has the wrong target")
    }
    let id = @identity.ReferenceId::ReferenceId(epoch, serial) catch {
      _ => raise InvalidWire("invalid reference identity")
    }
    let binding = @identity.ReferenceBindingId::ReferenceBindingId(
      epoch, binding,
    ) catch {
      _ => raise InvalidWire("invalid reference binding identity")
    }
    references.push(LiveReference(id, fact, Bound(binding, definition.id)))
  }
  // Received maps are immutable capabilities, never authoring-counter owners.
  SourceMap(epoch, 0L, atoms, literals, definitions, references)
}

///|
fn decode_playback_wire(
  wire : String,
  catalog : @palette.Catalog,
) -> PlaybackInput raise PlaybackWireError {
  guard wire.length() <= PLAYBACK_WIRE_LIMIT else {
    raise InvalidWire("playback input exceeds wire limit")
  }
  let json = @json.parse(wire) catch {
    _ => raise InvalidWire("invalid playback input JSON")
  }
  guard json is Object(fields) &&
    fields.get("schema") is Some(Number(2, ..)) &&
    fields.get("text") is Some(String(input)) else {
    raise InvalidWire("invalid playback input envelope")
  }
  guard input.length() <= MAX_SOURCE_LENGTH else {
    raise InvalidWire("playback source exceeds 8192 characters")
  }
  match fields.get("draft") {
    // Text without a draft: the receiver makes its source map, as a Draft
    // with no history would.
    None => {
      guard fields.length() == 2 else {
        raise InvalidWire("unexpected playback input field")
      }
      PlaybackInput::text(input, catalog~) catch {
        _ => raise InvalidWire("no source identity left for text input")
      }
    }
    Some(Object(draft)) => {
      guard fields.length() == 3 &&
        draft.length() == 2 &&
        draft.get("version") is Some(version) &&
        draft.get("sourceMap") is Some(sources) else {
        raise InvalidWire("invalid playback draft")
      }
      PlaybackInput(
        input,
        decode_draft_version(version),
        decode_source_map(sources, input, catalog),
        catalog,
      )
    }
    Some(_) => raise InvalidWire("invalid playback draft")
  }
}

///|
/// Restore a transported capability without minting or inferring source identities.
/// The receiver supplies the matching project catalog; it is not on the wire.
/// Compilation still performs strict grammar and runtime admission checks.
pub fn PlaybackInput::decode_wire(
  wire : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> Result[PlaybackInput, String] {
  try decode_playback_wire(wire, catalog) catch {
    InvalidWire(message) => Err(message)
  } noraise {
    input => Ok(input)
  }
}

///|
/// The problem as a page shows it: what kind it is, and where a mistake stands.
pub fn SourceProblem::wire_json(self : SourceProblem) -> Json {
  let message = Json(self.message())
  match self {
    Mistake(at, _) | Answered(at, _, _) =>
      { "kind": "mistake", "at": Json(at), "message": message }
    // Its place is told in words.
    OverLimit(Exhausted(_)) =>
      { "kind": "over-limit", "message": Json("\{self}") }
    OverLimit(_) => { "kind": "over-limit", "message": message }
    Internal(_) => { "kind": "internal", "message": message }
  }
}

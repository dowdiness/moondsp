///|
priv enum ReferenceProblem {
  UndefinedName
  DuplicateName
  OpaqueScope
}

///|
priv struct RecognizedAtom {
  kind : String
  span : MiniSpan
}

///|
fn RecognizedAtom::RecognizedAtom(
  kind : String,
  span : MiniSpan,
) -> RecognizedAtom {
  { kind, span, }
}

///|
priv struct RecognizedLiteral {
  kind : String
  span : MiniSpan
}

///|
fn RecognizedLiteral::RecognizedLiteral(
  kind : String,
  span : MiniSpan,
) -> RecognizedLiteral {
  { kind, span, }
}

///|
priv struct RecognizedDefinition {
  name : String
  span : MiniSpan
  visible_after : Int32
}

///|
fn RecognizedDefinition::RecognizedDefinition(
  name : String,
  span : MiniSpan,
  visible_after : Int32,
) -> RecognizedDefinition {
  { name, span, visible_after, }
}

///|
priv struct RecognizedReference {
  name : String
  span : MiniSpan
  opaque_scope : Bool
}

///|
fn RecognizedReference::RecognizedReference(
  name : String,
  span : MiniSpan,
  opaque_scope : Bool,
) -> RecognizedReference {
  { name, span, opaque_scope, }
}

///|
#derive(Eq)
priv enum MiniSourceMode {
  Pattern
  Song
}

///|
priv struct SourceRecognition {
  atoms : Array[RecognizedAtom]
  literals : Array[RecognizedLiteral]
  definitions : Array[RecognizedDefinition]
  references : Array[RecognizedReference]
  mode : MiniSourceMode?
}

///|
fn SourceRecognition::SourceRecognition(
  atoms : Array[RecognizedAtom],
  literals : Array[RecognizedLiteral],
  definitions : Array[RecognizedDefinition],
  references : Array[RecognizedReference],
  mode : MiniSourceMode?,
) -> SourceRecognition {
  { atoms, literals, definitions, references, mode, }
}

///|
fn[A] unique_definition(
  candidates : Iter[A],
  opaque_scope : Bool,
) -> Result[A, ReferenceProblem] {
  guard !opaque_scope else { return Err(OpaqueScope) }
  let mut found : A? = None
  for candidate in candidates {
    guard found is None else { return Err(DuplicateName) }
    found = Some(candidate)
  }
  match found {
    Some(value) => Ok(value)
    None => Err(UndefinedName)
  }
}

///|
/// Records a quoted pattern literal and its complete words. Damaged notation
/// keeps the words written before its mistake.
fn Parser::record_literal_facts(
  self : Parser,
  kind : MiniLiteral,
  notation : QuotedNotation,
) -> Unit {
  let (literal_kind, atom_kind, complete_words) = match kind {
    Sound =>
      ("drum", "sound", notation.complete_words(sound_names(self.catalog)))
    Note => ("note", "note", notation.complete_words(pitches()))
    Chord => ("chord", "chord", notation.complete_words(chord_names()))
  }
  self.recognized_literals.push(
    RecognizedLiteral(literal_kind, {
      start: notation.at,
      end: notation.at + notation.text.length(),
    }),
  )
  for span in complete_words {
    self.recognized_atoms.push(RecognizedAtom(atom_kind, span))
  }
}

///|
/// The spans of the complete words of this notation, in source order.
fn[W] QuotedNotation::complete_words(
  self : QuotedNotation,
  vocabulary : NotationVocabulary[W],
) -> Array[MiniSpan] {
  match NotationSyntax::read(self.text, vocabulary, at=self.at) {
    Parsed(syntax) => {
      let spans = []
      syntax.each_word((_, span) => spans.push(span))
      spans
    }
    Damaged(complete_words~, ..) => complete_words
  }
}

///|
fn Parser::record_reference_fact(
  self : Parser,
  name : String,
  start : Int32,
  end : Int32,
) -> Unit {
  self.recognized_references.push(
    RecognizedReference(name, { start, end, }, false),
  )
}

///|
/// Expressions contain no semicolons or declaration keywords. Scan beyond parse
/// failures so a missing terminator cannot hide another declaration. Quotes,
/// comments and identifiers follow the parser's lexical rules.
fn mini_recognition_boundary(parser : Parser) -> (Int32, Bool) {
  let start = parser.pos
  let input = parser.input
  let mut hides_declaration = false
  let mut member_name = false
  let mut can_end_primary = false
  while !parser.at_end() {
    if mini_opaque_end(input, parser.pos) is Some(end_) {
      if input[parser.pos] == '"' {
        member_name = false
        can_end_primary = false
      }
      parser.pos = end_
    } else if input[parser.pos] == ';' {
      break
    } else if mini_is_space(input[parser.pos]) {
      parser.pos += 1
    } else {
      let token_start = parser.pos
      if parser.read_ident() == "let" && !member_name {
        hides_declaration = true
      }
      // Whitespace/comments do not end a member-name position.
      member_name = can_end_primary &&
        parser.pos == token_start &&
        input[token_start] == '.'
      can_end_primary = parser.pos > token_start || input[token_start] == ')'
      if parser.pos == token_start {
        parser.pos += 1
      }
    }
  }
  let boundary = parser.pos
  parser.pos = start
  (boundary, hides_declaration)
}

///|
fn recognize_expression(
  parser : Parser,
  scope_opaque : Bool,
  references : Array[RecognizedReference],
) -> Unit {
  let first_reference = parser.recognized_references.length()
  try parser.parse_syntax_expr() catch {
    _ => ()
  } noraise {
    _ => ()
  }
  for reference in parser.recognized_references[first_reference:] {
    references.push(
      RecognizedReference(reference.name, reference.span, scope_opaque),
    )
  }
}

///|
fn mini_next_line_start(input : String, from : Int32, limit : Int32) -> Int32 {
  let mut pos = from
  while pos < limit && input[pos] != '\n' {
    pos += 1
  }
  if pos < limit {
    pos + 1
  } else {
    limit
  }
}

///|
/// Keep only newly recorded facts that end at or before `cutoff` so line-level
/// recovery on a failed layer neither leaks cross-line artifacts nor duplicates
/// facts that the next line will parse cleanly.
fn retain_recognized_before(
  parser : Parser,
  atoms_before : Int32,
  literals_before : Int32,
  refs_before : Int32,
  cutoff : Int32,
) -> Unit {
  let kept_atoms : Array[RecognizedAtom] = []
  for atom in parser.recognized_atoms[atoms_before:] {
    if atom.span.end <= cutoff {
      kept_atoms.push(atom)
    }
  }
  while parser.recognized_atoms.length() > atoms_before {
    ignore(parser.recognized_atoms.pop())
  }
  for atom in kept_atoms {
    parser.recognized_atoms.push(atom)
  }
  let kept_literals : Array[RecognizedLiteral] = []
  for literal in parser.recognized_literals[literals_before:] {
    if literal.span.end <= cutoff {
      kept_literals.push(literal)
    }
  }
  while parser.recognized_literals.length() > literals_before {
    ignore(parser.recognized_literals.pop())
  }
  for literal in kept_literals {
    parser.recognized_literals.push(literal)
  }
  let kept_refs : Array[RecognizedReference] = []
  for reference in parser.recognized_references[refs_before:] {
    if reference.span.end <= cutoff {
      kept_refs.push(reference)
    }
  }
  while parser.recognized_references.length() > refs_before {
    ignore(parser.recognized_references.pop())
  }
  for reference in kept_refs {
    parser.recognized_references.push(reference)
  }
}

///|
/// Recognize all top-level pattern layers up to `parser.limit`, supporting both
/// bare newline-separated layers and optional `$:` prefixes, with line-level
/// error recovery so a syntax mistake on one layer preserves recognition on
/// subsequent layers.
fn recognize_pattern_layers(
  parser : Parser,
  scope_opaque : Bool,
  references : Array[RecognizedReference],
) -> Unit {
  while true {
    parser.skip_whitespace()
    guard !parser.at_end() else { break }
    if parser.at_dollar_prefix() {
      parser.recognized_pattern = true
      parser.pos += 2
      parser.skip_whitespace()
      if parser.at_end() || parser.at_dollar_prefix() {
        continue
      }
    }
    let layer_start = parser.pos
    let atoms_before = parser.recognized_atoms.length()
    let literals_before = parser.recognized_literals.length()
    let refs_before = parser.recognized_references.length()
    let succeeded = try {
      ignore(parser.parse_syntax_expr())
      true
    } catch {
      _ => false
    }
    if !succeeded {
      let next_line = mini_next_line_start(
        parser.input,
        layer_start,
        parser.limit,
      )
      retain_recognized_before(
        parser, atoms_before, literals_before, refs_before, next_line,
      )
      for reference in parser.recognized_references[refs_before:] {
        references.push(
          RecognizedReference(reference.name, reference.span, scope_opaque),
        )
      }
      parser.pos = next_line
      continue
    }
    for reference in parser.recognized_references[refs_before:] {
      references.push(
        RecognizedReference(reference.name, reference.span, scope_opaque),
      )
    }
    let saw_newline = parser.skip_whitespace_saw_newline()
    if parser.at_end() {
      break
    }
    if !saw_newline {
      parser.pos = mini_next_line_start(parser.input, parser.pos, parser.limit)
    }
  }
}

///|
/// Recognize section-body literals and name uses independently of layout.
/// A damaged section does not hide later complete section bodies.
fn Parser::recognize_song_sections(
  self : Parser,
  scope_opaque : Bool,
  references : Array[RecognizedReference],
) -> Unit {
  let mut cursor = 0
  while cursor < self.input.length() {
    if self.input[cursor] == '"' {
      cursor += 1
      while cursor < self.input.length() && self.input[cursor] != '"' {
        cursor += 1
      }
      if cursor < self.input.length() {
        cursor += 1
      }
    } else if mini_comment_end(self.input, cursor) is Some(end_) {
      cursor = end_
    } else if cursor + 1 < self.input.length() &&
      self.input[cursor] == '/' &&
      self.input[cursor + 1] == '*' {
      break
    } else {
      self.pos = cursor
      if self.read_call(SongItem::parse) is Some(Section) {
        let first_reference = self.recognized_references.length()
        let body_start = try {
          self.skip_whitespace()
          ignore(self.read_quoted_string())
          self.skip_whitespace()
          self.expect_char(',')
          self.skip_whitespace()
          ignore(self.read_song_rational("section length"))
          self.skip_whitespace()
          self.expect_char(',')
          self.skip_whitespace()
          self.pos
        } catch {
          _ => cursor + 1
        }
        if body_start > cursor + 1 {
          self.pos = body_start
          try self.parse_syntax_expr() catch {
            _ => ()
          } noraise {
            _ => ()
          }
          for reference in self.recognized_references[first_reference:] {
            references.push(
              RecognizedReference(reference.name, reference.span, scope_opaque),
            )
          }
          cursor = if self.pos > body_start { self.pos } else { body_start + 1 }
        } else {
          cursor += 1
        }
      } else {
        cursor += 1
      }
    }
  }
}

///|
fn recognize_mini_source(
  input : String,
  catalog~ : @sound.Catalog,
) -> SourceRecognition {
  let parser = Parser(input, catalog~)
  parser.recognition = true
  let definitions : Array[RecognizedDefinition] = []
  let references : Array[RecognizedReference] = []
  let mut scope_opaque = false
  let mut mode : MiniSourceMode? = None
  while true {
    parser.limit = input.length()
    parser.skip_whitespace()
    guard !parser.at_end() else { break }
    let start = parser.pos
    let header = try parser.read_binding_name() catch {
      _ => Err(())
    } noraise {
      name => Ok(name)
    }
    let body_start = parser.pos
    match header {
      Ok(Some(_)) => ()
      _ => parser.pos = start
    }
    let (boundary, hides_declaration) = mini_recognition_boundary(parser)
    parser.pos = body_start
    match header {
      Ok(Some(name)) => {
        // A complete declaration name remains itself while its body is invalid.
        // Without a certain terminator it cannot be a preceding visible target.
        definitions.push(
          RecognizedDefinition(
            name,
            parser.last_binding_span,
            if boundary < input.length() {
              boundary + 1
            } else {
              input.length() + 1
            },
          ),
        )
        parser.limit = boundary
        recognize_expression(parser, scope_opaque, references)
        scope_opaque = scope_opaque || hides_declaration
        guard boundary < input.length() else { break }
        parser.pos = boundary + 1
      }
      Err(_) => {
        scope_opaque = true
        guard boundary < input.length() else { break }
        parser.pos = boundary + 1
      }
      Ok(None) => {
        parser.pos = start
        // Tempo and delay are declarations, not expression references.
        match parser.read_call(Declaration::parse) {
          Some(Bpm) => {
            try parser.parse_bpm_statement(start) catch {
              _ => ()
            } noraise {
              _ => ()
            }
            scope_opaque = scope_opaque || hides_declaration
            guard boundary < input.length() else { break }
            parser.pos = boundary + 1
            continue
          }
          Some(Delay) => {
            try parser.parse_delay_statement(start) catch {
              _ => ()
            } noraise {
              _ => ()
            }
            scope_opaque = scope_opaque || hides_declaration
            guard boundary < input.length() else { break }
            parser.pos = boundary + 1
            continue
          }
          Some(Master) => {
            try parser.parse_master_statement(start) catch {
              _ => ()
            } noraise {
              _ => ()
            }
            scope_opaque = scope_opaque || hides_declaration
            guard boundary < input.length() else { break }
            parser.pos = boundary + 1
            continue
          }
          None => ()
        }
        if parser.read_call(Arrangement::parse) is Some(Song) {
          mode = Some(Song)
          parser.recognize_song_sections(scope_opaque, references)
          break
        }
        parser.pos = start
        parser.recognized_pattern = false
        parser.limit = boundary
        recognize_pattern_layers(parser, scope_opaque, references)
        if parser.recognized_pattern {
          mode = Some(Pattern)
        }
        guard boundary < input.length() else { break }
        // An unknown preceding statement may hide a declaration. Never
        // clear this uncertainty just because a later header is certain.
        scope_opaque = true
        parser.pos = boundary + 1
      }
    }
  }
  SourceRecognition(
    parser.recognized_atoms,
    parser.recognized_literals,
    definitions,
    references,
    mode,
  )
}

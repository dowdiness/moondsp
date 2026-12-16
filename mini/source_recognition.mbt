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
priv struct RecognitionLog {
  atoms : Array[RecognizedAtom]
  literals : Array[RecognizedLiteral]
  references : Array[RecognizedReference]
}

///|
fn RecognitionLog::RecognitionLog() -> RecognitionLog {
  { atoms: [], literals: [], references: [], }
}

///|
#valtype
priv struct RecognitionCheckpoint {
  atoms : Int32
  literals : Int32
  references : Int32
}

///|
fn RecognitionLog::checkpoint(self : RecognitionLog) -> RecognitionCheckpoint {
  {
    atoms: self.atoms.length(),
    literals: self.literals.length(),
    references: self.references.length(),
  }
}

///|
/// Keep only newly recorded facts since `mark` that end at or before `cutoff`
/// so line-level recovery on a failed layer neither leaks cross-line artifacts
/// nor duplicates facts that the next line will parse cleanly.
fn RecognitionLog::retain_before(
  self : RecognitionLog,
  mark : RecognitionCheckpoint,
  cutoff : Int32,
) -> Unit {
  retain_tail(self.atoms, mark.atoms, a => a.span.end <= cutoff)
  retain_tail(self.literals, mark.literals, l => l.span.end <= cutoff)
  retain_tail(self.references, mark.references, r => r.span.end <= cutoff)
}

///|
fn RecognitionLog::push_references_since(
  self : RecognitionLog,
  mark : RecognitionCheckpoint,
  scope_opaque : Bool,
  out : Array[RecognizedReference],
) -> Unit {
  for reference in self.references[mark.references:] {
    out.push(RecognizedReference(reference.name, reference.span, scope_opaque))
  }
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
  self.recognition_log.literals.push(
    RecognizedLiteral(literal_kind, {
      start: notation.at,
      end: notation.at + notation.text.length(),
    }),
  )
  for span in complete_words {
    self.recognition_log.atoms.push(RecognizedAtom(atom_kind, span))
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
  self.recognition_log.references.push(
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
  let mark = parser.recognition_log.checkpoint()
  try parser.parse_syntax_expr() catch {
    _ => ()
  } noraise {
    _ => ()
  }
  parser.recognition_log.push_references_since(mark, scope_opaque, references)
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
/// Compact elements in `items[from:]` in place, keeping only those satisfying
/// `keep` while preserving their order.
fn[T] retain_tail(
  items : Array[T],
  from : Int32,
  keep : (T) -> Bool raise?,
) -> Unit raise? {
  let end = for read in from..<items.length(); write = from {
    let item = items[read]
    if keep(item) {
      if write != read {
        items[write] = item
      }
      continue write + 1
    }
    continue write
  } nobreak {
    write
  }
  items.truncate(end)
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
    let mark = parser.recognition_log.checkpoint()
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
      parser.recognition_log.retain_before(mark, next_line)
      parser.pos = next_line
    }
    parser.recognition_log.push_references_since(mark, scope_opaque, references)
    if !succeeded {
      continue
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
        let mark = self.recognition_log.checkpoint()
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
          self.recognition_log.push_references_since(
            mark, scope_opaque, references,
          )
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
    parser.recognition_log.atoms,
    parser.recognition_log.literals,
    definitions,
    references,
    mode,
  )
}

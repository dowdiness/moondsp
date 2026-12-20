///|
priv struct SongPartSpec {
  at : Int32
  /// The id written with `part_id`, if any.
  id : String?
  name : String
  section_name : String
  section_at : Int32
  /// The written start and where it was written.
  start : (@time.Rational, Int32)?
}

///|
priv struct SongFillSpec {
  at : Int32
  prefix : String
  section_name : String
  section_at : Int32
}

///|
/// The written arrangement and its display names, before lowering.
priv struct SongBody {
  song : @song.Song[ExprId]
  outline : Array[PartOutline]
  repeat_at : Int32?
}

///|
#derive(Eq, Debug)
pub(all) struct PartOutline {
  id : @identity.OccurrenceId
  name : String
  section : String
  span : @pattern.TimeSpan
}

///|
/// Read a finite arrangement and its tempo. Render the full source with
/// `@render.audio` to keep playback directives and mixer settings.
///
/// Grammar:
/// - `song(item, ...)`
/// - `bpm(number)`
/// - `section("name", length, pattern_expr)`
/// - `part("occurrence", "section"[, start])`
/// - `part_id("id", "display name", "section"[, start])`
/// - `fill("prefix", "section")`
///
/// `pattern_expr` is the existing pattern mini-notation surface, such as
/// `s("bd sd")`, `note("60 64")`, `stack(...)`, and method chains. Accepts
/// a tempo before or inside the song. The result is one finite arrangement,
/// with untracked section patterns. Use `song.repeat()` to loop it.
pub fn parse_song(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> @song.Song[@score.Pattern] raise SourceProblem {
  guard !input.is_empty() else { raise Mistake(0, "empty input") }
  guard input.length() <= DRAFT_SOURCE_LIMIT else { raise OverLimit(Length) }
  let p = Parser(input, catalog~)
  let header = p.parse_header()
  match (header.delay, header.master) {
    (Some((at, _)), _) | (_, Some((at, _))) =>
      raise Mistake(at, "use @render.audio(text) to keep the mixer settings")
    _ => ()
  }
  guard header.song_at is Some(song_at) else {
    raise Mistake(p.pos, "expected 'song('")
  }
  let parsed = p.parse_song_body(song_at, header.bpm)
  if parsed.repeat_at is Some(at) {
    raise Mistake(
      at, "remove .repeat() and call song.repeat() on the parsed song",
    )
  }
  let builder = MiniDocBuilder()
  builder.build_expressions(
    p.expressions,
    reachable_expressions(p.expressions, Arrangement(parsed.song, false)),
  )
  let let_prefix = {
    let buf = StringBuilder()
    let mut rest = input[:song_at]
    while true {
      rest = rest.trim_start()
      if rest.has_prefix("let ") ||
        rest.has_prefix("let\t") ||
        rest.has_prefix("let\n") {
        match rest.find(";") {
          Some(semi) => {
            buf.write_stringview(rest[:semi + 1])
            buf.write_char('\n')
            rest = rest[semi + 1:]
          }
          None => break
        }
      } else {
        match rest.find(";") {
          Some(semi) => rest = rest[semi + 1:]
          None => break
        }
      }
    }
    buf.to_string()
  }
  let docs = parsed.song.map(id => (id, builder.expression_docs[id.0]))
  for occurrence in docs.occurrences() {
    for layer in occurrence.section().layers() {
      check_doc_lowerable(layer.content().1, builder.layers)
    }
  }
  p.construction.require_lowerable()
  let compiled : Array[(ScoreDoc, @score.Pattern)] = []
  docs.map(pair => {
    let (id, doc) = pair
    if compiled.search_by(entry => physical_equal(entry.0, doc)) is Some(index) {
      return compiled[index].1
    }
    let span = p.expressions[id.0].span
    let source = let_prefix + input[span.start:span.end].to_owned()
    let snapshot = doc.lower() catch { error => raise lowering(error) }
    let pattern = @score.Pattern::from_mini(source, catalog, snapshot)
    compiled.push((doc, pattern))
    pattern
  })
}

///|
/// Different fill lengths create distinct sections with the same document.
/// Only share the very same document, never two similar source locations.
fn[T] lower_sections(
  song : @song.Song[ScoreDoc],
  layers : LayerIndex,
  construction : Construction,
  lower : (ScoreDoc) -> T raise @pattern.PatternDocError,
) -> @song.Song[T] raise SourceProblem {
  for occurrence in song.occurrences() {
    for layer in occurrence.section().layers() {
      check_doc_lowerable(layer.content(), layers)
    }
  }
  construction.require_lowerable()
  let compiled : Array[(ScoreDoc, T)] = []
  song.map(doc => {
    if compiled.search_by(pair => physical_equal(pair.0, doc)) is Some(index) {
      return compiled[index].1
    }
    let content = lower(doc) catch { error => raise lowering(error) }
    compiled.push((doc, content))
    content
  })
}

///|
/// The items of the `song(` opened at `song_start`, from after its `(`, each
/// section's content its resolved expression root.
fn Parser::parse_song_body(
  self : Parser,
  song_start : Int32,
  authored_bpm : Double?,
) -> SongBody raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  guard !self.at_end() && self.input[self.pos] != ')' else {
    raise Mistake(song_start, "song() requires at least one item")
  }
  let sections : Map[String, @song.Section[ExprId]] = Map([])
  let part_specs : Array[SongPartSpec] = []
  let fill_specs : Array[SongFillSpec] = []
  let mut bpm = authored_bpm
  while true {
    bpm = self.parse_song_item(sections, part_specs, fill_specs, bpm)
    self.skip_whitespace()
    guard !self.at_end() && self.input[self.pos] == ',' else { break }
    self.pos += 1
  }
  self.expect_close_paren(open_at)
  check_part_identities(part_specs)
  let parts = [ for spec in part_specs => spec.to_part(sections) ]
  let mut cursor = @time.Rational::from_int(0)
  for spec in part_specs {
    let section = resolve_song_section(
      sections,
      spec.section_name,
      at=spec.section_at,
    )
    let start = match spec.start {
      Some((start, _)) => start
      None => cursor
    }
    guard start.checked_add(section.length_cycles()) is Some(end_) else {
      raise OverLimit(
        ArrangementExpansion({
          metric: Magnitude,
          measured: None,
          limit: playback_magnitude_limit,
          section: Some(spec.section_name),
          layer: None,
        }),
      )
    }
    if end_ > cursor {
      cursor = end_
    }
  }
  let mut song = song_of(parts, bpm?, at=song_start)
  // Names by identity, so a fill that repeats a part says which.
  let taken : Map[String, String] = Map([])
  let sections_of : Map[String, String] = Map([])
  for spec in part_specs {
    taken[spec.identity()] = spec.name
    sections_of[spec.identity()] = spec.section_name
  }
  for fill in fill_specs {
    let section = resolve_song_section(
      sections,
      fill.section_name,
      at=fill.section_at,
    )
    let gaps = song.gap_spans()
    for index, gap in gaps {
      let name = "\{fill.prefix}:\{index}"
      let identity = @identity.encode_name(name)
      if taken.get(identity) is Some(existing) {
        raise Mistake(
          fill.at,
          if existing == name {
            "duplicate song part '\{name}'"
          } else {
            "duplicate song part id '\{name}'"
          },
        )
      }
      taken[identity] = name
      sections_of[identity] = fill.section_name
      guard gap.end_.checked_sub(gap.begin) is Some(gap_duration) &&
        gap.begin.checked_add(gap_duration) is Some(_) else {
        raise OverLimit(
          ArrangementExpansion({
            metric: Magnitude,
            measured: None,
            limit: playback_magnitude_limit,
            section: Some(fill.section_name),
            layer: None,
          }),
        )
      }
      let section = resized_section(section, gap_duration)
      // A gap lies inside the song, so it starts at or after 0.
      let part = @song.SongPart::at(
        id=occurrence_id(identity),
        start=gap.begin,
        section~,
      ) catch {
        NegativeStart => raise Internal("fill '\{name}' starts before zero")
      }
      parts.push(part)
    }
    song = song_of(parts, bpm?, at=fill.at)
  }
  let used : Map[Int32, Unit] = Map([])
  let outline = song
    .occurrences()
    .iter()
    .map(occurrence => {
      let identity = occurrence.id().value()
      guard taken.get(identity) is Some(name) &&
        sections_of.get(identity) is Some(section) else {
        abort("every part of a Mini song is named")
      }
      for layer in occurrence.section().layers() {
        let root = layer.content().0
        if !used.contains(root) {
          let expr = self.expressions[root]
          self.construction.roots.push((expr.span.start, expr.visits))
          used[root] = ()
        }
      }
      { id: occurrence.id(), name, section, span: occurrence.span(), }
    })
    .collect()
  { song, outline, repeat_at: self.read_repeat(), }
}

///|
fn Parser::read_repeat(self : Parser) -> Int32? raise SourceProblem {
  self.skip_whitespace()
  let repeat_at = if !self.at_end() && self.input[self.pos] == '.' {
    self.pos += 1
    let method_at = self.pos
    let name = self.read_ident()
    guard ArrangementMethod::parse(name) is Some(Repeat) else {
      let message = "unknown song method '\{name}'"
      if method_hint(
          name,
          ArrangementMethod::all().map(ArrangementMethod::name),
        )
        is Some(hint) {
        raise Mistake(method_at, "\{message}; \{hint}")
      }
      raise Mistake(method_at, message)
    }
    let open_at = self.expect_open_paren()
    self.expect_close_paren(open_at)
    Some(method_at - 1)
  } else {
    None
  }
  self.skip_whitespace()
  guard self.at_end() else {
    raise Mistake(
      self.pos,
      "unexpected trailing input '\{self.input[self.pos:].to_owned()}'",
    )
  }
  repeat_at
}

///|
fn Parser::parse_song_item(
  self : Parser,
  sections : Map[String, @song.Section[ExprId]],
  part_specs : Array[SongPartSpec],
  fill_specs : Array[SongFillSpec],
  bpm : Double?,
) -> Double? raise SourceProblem {
  self.skip_whitespace()
  let item_start = self.pos
  guard self.read_call(SongItem::parse) is Some(item) else {
    let expected = or_list(SongItem::all().map(item => "\{item.name()}(...)"))
    raise Mistake(item_start, "expected \{expected}")
  }
  match item {
    Section => {
      let (name, section) = self.parse_song_section(item_start)
      if sections.contains(name) {
        raise Mistake(item_start, "duplicate section '\{name}'")
      }
      sections[name] = section
    }
    Bpm => {
      if bpm is Some(_) {
        raise Mistake(item_start, "duplicate bpm(...)")
      }
      return Some(self.parse_bpm(item_start))
    }
    PartId => part_specs.push(self.parse_song_part_with_id(item_start))
    Part => part_specs.push(self.parse_song_part(item_start))
    Fill => fill_specs.push(self.parse_song_fill(item_start))
  }
  bpm
}

///|
fn Parser::parse_bpm(
  self : Parser,
  item_start : Int32,
) -> Double raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let value = self.read_number()
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  guard value > 0.0 else {
    raise Mistake(item_start, "bpm() requires a positive number, got \{value}")
  }
  value
}

///|
fn Parser::parse_song_section(
  self : Parser,
  item_start : Int32,
) -> (String, @song.Section[ExprId]) raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let name = self.read_quoted_string()
  self.expect_comma()
  let length_cycles = self.read_song_rational("section length")
  self.expect_comma()
  // A section plays only within its occurrences, which `arrangement` bounds,
  // so it is not overlaid with the other sections.
  let syntax = self.resolve(self.parse_syntax_expr())
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  let compile_error = Internal("could not compile section '\{name}'")
  let length_error = Mistake(
    item_start,
    "section '\{name}' requires a positive length",
  )
  let id = @identity.SectionId::from_name(name) catch {
    _ => raise Mistake(item_start, "empty section name")
  }
  let section = @song.Section(id~, length_cycles~, layers=[
    @song.SectionLayer(id=@identity.SectionLayerId::main(), content=syntax),
  ]) catch {
    NonPositiveLength => raise length_error
    _ => raise compile_error
  }
  (name, section)
}

///|
fn Parser::parse_song_part(
  self : Parser,
  item_start : Int32,
) -> SongPartSpec raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let name = self.read_quoted_string()
  self.expect_comma()
  self.skip_whitespace()
  let section_at = self.pos
  let section_name = self.read_quoted_string()
  let start = self.read_optional_song_start(open_at)
  { at: item_start, id: None, name, section_name, section_at, start, }
}

///|
fn Parser::parse_song_part_with_id(
  self : Parser,
  item_start : Int32,
) -> SongPartSpec raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let id = self.read_quoted_string()
  self.expect_comma()
  let name = self.read_quoted_string()
  self.expect_comma()
  self.skip_whitespace()
  let section_at = self.pos
  let section_name = self.read_quoted_string()
  let start = self.read_optional_song_start(open_at)
  { at: item_start, id: Some(id), name, section_name, section_at, start, }
}

///|
fn Parser::parse_song_fill(
  self : Parser,
  item_start : Int32,
) -> SongFillSpec raise SourceProblem {
  let open_at = self.pos - 1
  self.skip_whitespace()
  let prefix = self.read_quoted_string()
  self.expect_comma()
  self.skip_whitespace()
  let section_at = self.pos
  let section_name = self.read_quoted_string()
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  { at: item_start, prefix, section_name, section_at, }
}

///|
fn Parser::read_optional_song_start(
  self : Parser,
  open_at : Int32,
) -> (@time.Rational, Int32)? raise SourceProblem {
  self.skip_whitespace()
  let start = if !self.at_end() && self.input[self.pos] == ',' {
    self.pos += 1
    self.skip_whitespace()
    let at = self.pos
    Some((self.read_song_rational("part start"), at))
  } else {
    None
  }
  self.skip_whitespace()
  self.expect_close_paren(open_at)
  start
}

///|
fn Parser::expect_comma(self : Parser) -> Unit raise SourceProblem {
  self.skip_whitespace()
  self.expect_char(',')
  self.skip_whitespace()
}

///|
fn Parser::read_song_rational(
  self : Parser,
  label : String,
) -> @time.Rational raise SourceProblem {
  self.skip_whitespace()
  let value_start = self.pos
  let num = self.read_song_int(value_start, label)
  let mut den = 1
  if !self.at_end() && self.input[self.pos] == '/' {
    self.pos += 1
    den = self.read_song_int(value_start, label)
  }
  guard den != 0 else {
    raise Mistake(value_start, "\{label} denominator cannot be zero")
  }
  @time.Rational(num.to_int64(), den.to_int64())
}

///|
fn Parser::read_song_int(
  self : Parser,
  err_pos : Int32,
  label : String,
) -> Int32 raise SourceProblem {
  let start = self.pos
  if !self.at_end() && self.input[self.pos] == '-' {
    self.pos += 1
  }
  let digits_start = self.pos
  while !self.at_end() &&
        self.input[self.pos] >= '0' &&
        self.input[self.pos] <= '9' {
    self.pos += 1
  }
  guard self.pos > digits_start else {
    self.pos = start
    raise Mistake(err_pos, "\{label} requires an integer")
  }
  let s = self.input[start:self.pos].to_owned()
  let mut value = 0
  let mut index = 0
  let negative = !s.is_empty() && s[0] == '-'
  if negative {
    index = 1
  }
  while index < s.length() {
    value = value * 10 + (s[index].to_int() - '0'.to_int())
    index += 1
  }
  if negative {
    -value
  } else {
    value
  }
}

///|
/// `identity`, already in the identity alphabet and checked non-empty.
fn occurrence_id(identity : String) -> @identity.OccurrenceId {
  @identity.OccurrenceId::from_string(identity) catch {
    _ => abort("encoded part names are valid identities")
  }
}

///|
/// The identity a part declares: its `part_id`, otherwise its name.
fn SongPartSpec::identity(self : SongPartSpec) -> String {
  @identity.encode_name(self.id.unwrap_or(self.name))
}

///|
/// Every part has an identity, and no two parts share one. A repeat is
/// reported where it repeats: as a repeated name when neither part wrote a
/// `part_id`, otherwise as a repeated id.
fn check_part_identities(
  specs : Array[SongPartSpec],
) -> Unit raise SourceProblem {
  let seen : Map[String, SongPartSpec] = Map([])
  for spec in specs {
    let identity = spec.identity()
    guard !identity.is_empty() else {
      raise Mistake(
        spec.at,
        if spec.id is Some(_) {
          "song part id cannot be empty"
        } else {
          "song part requires a name"
        },
      )
    }
    if seen.get(identity) is Some(first) {
      raise Mistake(
        spec.at,
        if first.id is None && spec.id is None {
          "duplicate song part '\{spec.name}'"
        } else {
          "duplicate song part id '\{spec.id.unwrap_or(spec.name)}'"
        },
      )
    }
    seen[identity] = spec
  }
}

///|
fn[C] resolve_song_section(
  sections : Map[String, @song.Section[C]],
  name : String,
  at~ : Int32,
) -> @song.Section[C] raise SourceProblem {
  match sections.get(name) {
    Some(section) => section
    None => raise Mistake(at, "unknown song section '\{name}'")
  }
}

///|
fn[C] SongPartSpec::to_part(
  self : SongPartSpec,
  sections : Map[String, @song.Section[C]],
) -> @song.SongPart[C] raise SourceProblem {
  let section = resolve_song_section(
    sections,
    self.section_name,
    at=self.section_at,
  )
  let id = occurrence_id(self.identity())
  match self.start {
    Some((start, at)) =>
      @song.SongPart::at(id~, start~, section~) catch {
        NegativeStart => raise Mistake(at, "part start cannot be negative")
      }
    None => @song.SongPart(id~, section~)
  }
}

///|
/// The song `parts` lay out. `check_part_identities` already reported a
/// repeated part where it repeats.
fn[C] song_of(
  parts : Array[@song.SongPart[C]],
  at~ : Int32,
  bpm? : Double,
) -> @song.Song[C] raise SourceProblem {
  @song.Song(parts~, bpm?) catch {
    InvalidBpm => raise Mistake(at, "bpm() requires a positive finite number")
    EmptySong => raise Mistake(at, "song() requires at least one part")
    DuplicateOccurrence(id) =>
      raise Internal("song part '\{id}' was not checked for repeats")
    DurationOverflow =>
      raise OverLimit(
        ArrangementExpansion({
          metric: Magnitude,
          measured: None,
          limit: playback_magnitude_limit,
          section: None,
          layer: None,
        }),
      )
  }
}

///|
/// `section` lasting `length` cycles, as a fill occurrence plays it.
fn[C] resized_section(
  section : @song.Section[C],
  length : @time.Rational,
) -> @song.Section[C] raise SourceProblem {
  @song.Section(
    id=section.id(),
    length_cycles=length,
    rate=section.rate(),
    layers=section.layers().to_owned(),
  ) catch {
    _ => raise Internal("fill of section '\{section.id().value()}'")
  }
}

///|
#derive(Eq, Debug)
pub(all) suberror PatternDocError {
  MissingNode(String)
  DuplicateNodeId(String)
  EmptyPatternDocs
  MissingAtomOrigin(@identity.PatternNodeId)
  MissingReferenceBinding(@identity.PatternNodeId)
  /// A control provider outside the bus signal set (ADR-0019): an opaque
  /// runtime pattern, or event selection inside the provider.
  UnsupportedControl(@identity.PatternNodeId)
}

///|
priv enum PatternDocNode[A] {
  /// A continuous control as both its query form and its allocation-free
  /// bus signal for one key, and the authored signal it compiles.
  Continuous(Pat[A], @control.Control, BusSignal, @identity.SourceAtomId?)
  Reference(PatternDoc[A], ReferenceBinding?, label~ : String?)
  Silence
  Pure(A)
  /// A pure value; the pattern carries its content signature. Without a
  /// source atom it has no exact origin.
  Atom(Pat[A], A, @identity.SourceAtomId?)
  Fast(@identity.PatternNodeId, TimeScale)
  Slow(@identity.PatternNodeId, TimeScale)
  Rev(@identity.PatternNodeId)
  Iter(@identity.PatternNodeId, @time.CycleCount)
  LoopCycle(@identity.PatternNodeId, @time.CycleLoop)
  Scramble(@identity.PatternNodeId, Scramble)
  Ply(@identity.PatternNodeId, PlyCount)
  /// The map sees each event's controls, read and written through the
  /// access its constructor captured.
  FilterMap(@identity.PatternNodeId, (A) -> A?, ControlAccess[A])
  Euclid(@identity.PatternNodeId, @rhythm.Rhythm)
  DegradeBy(@identity.PatternNodeId, Probability, Int32)
  Every(@identity.PatternNodeId, @time.CycleCount, @identity.PatternNodeId)
  Jux(@identity.PatternNodeId, @identity.PatternNodeId, ControlAccess[A])
  /// Left drives event structure and right supplies control buses (ADR-0019).
  MergeControl(@identity.PatternNodeId, PatternDoc[ControlMap])
  /// Right drives event structure and onset controls while sampling left's
  /// sounding values and preserving left's control buses without time-squeezing.
  RetriggerControl(
    @identity.PatternNodeId,
    PatternDoc[ControlMap],
    ControlAccess[A],
  )
  /// Each left-hand event takes the right-hand value at its onset; the value
  /// does not change while the event sounds, so it derives no bus.
  MergeValues(@identity.PatternNodeId, ProvidedValues[A])
  Sequence(Array[@identity.PatternNodeId])
  /// The weights `WeightedSlots` bounds.
  WeightedSequence(Array[@identity.PatternNodeId], Array[Int32])
  Stack(Array[@identity.PatternNodeId], attributable~ : Bool)
}

///|
/// The right side of `merge_values`, lowered once: the change each value
/// makes, and what the merge records of the provider document.
priv struct ProvidedValues[A] {
  changes : Pat[(A) -> A]
  /// When the provider is a single constant value (`Pure` or `Atom`, possibly
  /// through `Reference`), `apply` maps left-hand values directly in one layer
  /// with no provider query, onset requery, or fold.
  constant : ((A) -> A)?
  /// Every provider node, for the merged events' paths (ADR-0018).
  nodes : Array[@identity.PatternNodeId]
  revision : @identity.Revision
  cache_token : Array[Int64]
  /// What one query of `changes` costs.
  cost : NodeCost
}

///|
priv struct PatternDocEntry[A] {
  generation : Int64
  revision : @identity.Revision
  node : PatternDocNode[A]
  source_frame : @identity.SourceFrameId?
  entry_key : String?
}

///|
let pattern_node_generation_counter : Ref[Int64] = Ref(0L)

///|
fn next_pattern_node_generation() -> Int64 {
  pattern_node_generation_counter.val = pattern_node_generation_counter.val + 1L
  pattern_node_generation_counter.val
}

///|
fn[A] PatternDocNode::snapshot(self : PatternDocNode[A]) -> PatternDocNode[A] {
  match self {
    Sequence(children) => Sequence(children.copy())
    WeightedSequence(children, weights) =>
      WeightedSequence(children.copy(), weights.copy())
    Stack(children, attributable~) => Stack(children.copy(), attributable~)
    _ => self
  }
}

///|
/// Visit every `@identity.PatternNodeId` child stored in this node's own
/// document table, in canonical traversal order.
fn[A] PatternDocNode::for_each_local_child(
  self : PatternDocNode[A],
  visit : (@identity.PatternNodeId) -> Unit raise?,
) -> Unit raise? {
  match self {
    Continuous(_, _, _, _)
    | Reference(_, _, ..)
    | Silence
    | Pure(_)
    | Atom(_, _, _) => ()
    Fast(child, _)
    | Slow(child, _)
    | Rev(child)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
    | Ply(child, _)
    | FilterMap(child, _, _)
    | Euclid(child, _)
    | DegradeBy(child, _, _)
    | MergeControl(child, _)
    | RetriggerControl(child, _, _)
    | MergeValues(child, _) => visit(child)
    Every(plain, _, transformed) | Jux(plain, transformed, _) => {
      visit(plain)
      visit(transformed)
    }
    Sequence(children) | Stack(children, ..) | WeightedSequence(children, _) =>
      for child in children {
        visit(child)
      }
  }
}

///|
fn[A] PatternDocEntry::snapshot(
  self : PatternDocEntry[A],
) -> PatternDocEntry[A] {
  {
    generation: self.generation,
    revision: self.revision,
    node: self.node.snapshot(),
    source_frame: self.source_frame,
    entry_key: self.entry_key,
  }
}

///|
fn[A] copy_pattern_nodes(
  nodes : Map[String, PatternDocEntry[A]],
) -> Map[String, PatternDocEntry[A]] {
  let result : Map[String, PatternDocEntry[A]] = Map([])
  nodes.each(fn(id, entry) { result[id] = entry.snapshot() })
  result
}

///|
fn[A] singleton_pattern_nodes(
  id : @identity.PatternNodeId,
  node : PatternDocNode[A],
  entry_key? : String,
) -> Map[String, PatternDocEntry[A]] {
  let nodes : Map[String, PatternDocEntry[A]] = Map([])
  nodes[id.value()] = {
    generation: next_pattern_node_generation(),
    revision: @identity.Revision::zero(),
    node: node.snapshot(),
    source_frame: None,
    entry_key,
  }
  nodes
}

///|
fn[A] insert_pattern_node(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  node : PatternDocNode[A],
  revision~ : @identity.Revision,
  entry_key? : String,
) -> Unit raise PatternDocError {
  let key = id.value()
  if nodes.contains(key) {
    raise DuplicateNodeId(key)
  }
  nodes[key] = {
    generation: next_pattern_node_generation(),
    revision,
    node: node.snapshot(),
    source_frame: None,
    entry_key,
  }
}

///|
/// Merge two documents that may share identical ancestor nodes (same generation),
/// preserving DAG sharing while rejecting colliding distinct nodes.
fn[A] merge_shared_pattern_nodes(
  target : Map[String, PatternDocEntry[A]],
  source : Map[String, PatternDocEntry[A]],
) -> Unit raise PatternDocError {
  source.each((id, entry) => {
    match target.get(id) {
      Some(existing) =>
        if existing.generation != entry.generation {
          raise DuplicateNodeId(id)
        }
      None => target[id] = entry.snapshot()
    }
  })
}

///|
fn[A] aggregate_pattern_revision(
  docs : Array[PatternDoc[A]],
) -> @identity.Revision {
  let mut revision = @identity.Revision::zero()
  for doc in docs {
    revision = revision.combine(doc.revision)
  }
  revision.next()
}

///|
fn[A] replace_pattern_node(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  node : PatternDocNode[A],
) -> Unit raise PatternDocError {
  let key = id.value()
  match nodes.get(key) {
    None => raise MissingNode(key)
    Some(entry) =>
      nodes[key] = {
        generation: next_pattern_node_generation(),
        revision: entry.revision.next(),
        node: node.snapshot(),
        source_frame: None,
        entry_key: None,
      }
  }
}

///|
fn append_pattern_cache_token(
  target : Array[Int64],
  source : Array[Int64],
) -> Unit {
  for value in source {
    target.push(value)
  }
}

///|
fn pattern_cache_token_equal(left : Array[Int64], right : Array[Int64]) -> Bool {
  guard left.length() == right.length() else { return false }
  for index in 0..<left.length() {
    guard left[index] == right[index] else { return false }
  }
  true
}

///|
fn[A] pattern_node_cache_token_memoized(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  memo : Map[String, Array[Int64]],
) -> Array[Int64] raise PatternDocError {
  let key = id.value()
  if memo.get(key) is Some(token) {
    return token
  }
  guard nodes.get(key) is Some(entry) else { raise MissingNode(key) }
  let token : Array[Int64] = [entry.generation]
  if entry.node is WeightedSequence(_, weights) {
    for weight in weights {
      token.push(weight.to_int64())
    }
  }
  entry.node.for_each_local_child(child => {
    append_pattern_cache_token(
      token,
      pattern_node_cache_token_memoized(nodes, child, memo),
    )
  })
  match entry.node {
    Reference(definition, _, ..) =>
      append_pattern_cache_token(
        token,
        pattern_node_cache_token_memoized(definition.nodes, definition.root, {}),
      )
    MergeControl(_, right) | RetriggerControl(_, right, _) =>
      append_pattern_cache_token(
        token,
        pattern_node_cache_token_memoized(right.nodes, right.root, Map([])),
      )
    MergeValues(_, provided) =>
      append_pattern_cache_token(token, provided.cache_token)
    _ => ()
  }
  memo[key] = token
  token
}

///|
fn[A] pattern_node_revision(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
) -> @identity.Revision raise PatternDocError {
  let memo : Map[String, @identity.Revision] = Map([])
  pattern_node_revision_memoized(nodes, id, memo)
}

///|
fn[A] copy_reachable_pattern_nodes(
  source : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  target : Map[String, PatternDocEntry[A]],
) -> Unit raise PatternDocError {
  let key = id.value()
  if target.contains(key) {
    return
  }
  guard source.get(key) is Some(entry) else { raise MissingNode(key) }
  target[key] = entry.snapshot()
  entry.node.for_each_local_child(child => {
    copy_reachable_pattern_nodes(source, child, target)
  })
}

///|
fn[A] pattern_node_revision_memoized(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  memo : Map[String, @identity.Revision],
) -> @identity.Revision raise PatternDocError {
  let key = id.value()
  if memo.get(key) is Some(revision) {
    return revision
  }
  guard nodes.get(key) is Some(entry) else { raise MissingNode(key) }
  let mut revision = entry.revision
  entry.node.for_each_local_child(child => {
    revision = revision.combine(
      pattern_node_revision_memoized(nodes, child, memo),
    )
  })
  match entry.node {
    Reference(definition, _, ..) =>
      revision = revision.combine(definition.revision)
    MergeControl(_, right) | RetriggerControl(_, right, _) =>
      revision = revision.combine(right.revision)
    MergeValues(_, provided) => revision = revision.combine(provided.revision)
    _ => ()
  }
  memo[key] = revision
  revision
}

///|
#derive(Eq)
priv enum PatternNodePathLink {
  PathEnd
  PathLink(@identity.PatternNodeId, PatternNodePathLink)
}

///|
#derive(Eq, Debug)
pub struct PatternNodePath {
  priv root : @identity.PatternNodeId
  priv descendants : PatternNodePathLink
}

///|
impl Debug for PatternNodePathLink with fn to_repr(self) -> @debug.Repr {
  match self {
    PathEnd => {
      let nodes : Array[@identity.PatternNodeId] = []
      @debug.Repr(nodes)
    }
    PathLink(first, rest) => {
      let mut length = 1
      let mut next = rest
      while next is PathLink(_, tail) {
        length += 1
        next = tail
      }
      let nodes = Array::make(length, first)
      let mut index = 1
      next = rest
      while next is PathLink(id, tail) {
        nodes[index] = id
        index += 1
        next = tail
      }
      @debug.Repr(nodes)
    }
  }
}

///|
fn PatternNodePath::PatternNodePath(
  root : @identity.PatternNodeId,
  descendants~ : Array[@identity.PatternNodeId] = [],
) -> PatternNodePath {
  let mut linked = PathEnd
  for index = descendants.length() - 1; index >= 0; index = index - 1 {
    linked = PathLink(descendants[index], linked)
  }
  { root, descendants: linked, }
}

///|
pub fn PatternNodePath::leaf(self : PatternNodePath) -> @identity.PatternNodeId {
  let mut next = self.descendants
  let mut leaf = self.root
  while next is PathLink(id, rest) {
    leaf = id
    next = rest
  }
  leaf
}

///|
pub fn PatternNodePath::nodes(
  self : PatternNodePath,
) -> Array[@identity.PatternNodeId] {
  let mut length = 1
  let mut next = self.descendants
  while next is PathLink(_, rest) {
    length += 1
    next = rest
  }
  let nodes = Array::make(length, self.root)
  let mut index = 1
  next = self.descendants
  while next is PathLink(id, rest) {
    nodes[index] = id
    index += 1
    next = rest
  }
  nodes
}

///|
fn PatternNodePath::prepend(
  self : PatternNodePath,
  parent : @identity.PatternNodeId,
) -> PatternNodePath {
  { root: parent, descendants: PathLink(self.root, self.descendants), }
}

///|
/// One resolved name-use edge, distinct from graph/voice identity.
#derive(Eq, Debug)
pub struct ReferenceBinding {
  priv id : @identity.ReferenceBindingId
  priv reference : @identity.ReferenceId
  priv definition : @identity.DefinitionId
}

///|
fn ReferenceBinding::ReferenceBinding(
  id : @identity.ReferenceBindingId,
  reference : @identity.ReferenceId,
  definition : @identity.DefinitionId,
) -> ReferenceBinding {
  { id, reference, definition, }
}

///|
pub fn ReferenceBinding::id(
  self : ReferenceBinding,
) -> @identity.ReferenceBindingId {
  self.id
}

///|
pub fn ReferenceBinding::reference(
  self : ReferenceBinding,
) -> @identity.ReferenceId {
  self.reference
}

///|
pub fn ReferenceBinding::definition(
  self : ReferenceBinding,
) -> @identity.DefinitionId {
  self.definition
}

///|
#derive(Eq, Debug)
priv enum OriginBindings {
  End
  Link(ReferenceBinding, OriginBindings)
}

///|
/// Exact source identity. Bindings run from outer use site to inner definition.
#derive(Eq, Debug)
pub struct EventOrigin {
  priv atom : @identity.SourceAtomId
  priv bindings : OriginBindings
}

///|
fn EventOrigin::EventOrigin(
  atom : @identity.SourceAtomId,
  bindings~ : OriginBindings = End,
) -> EventOrigin {
  { atom, bindings, }
}

///|
pub fn EventOrigin::atom(self : EventOrigin) -> @identity.SourceAtomId {
  self.atom
}

///|
pub fn EventOrigin::bindings(self : EventOrigin) -> Array[ReferenceBinding] {
  let result = []
  for remaining = self.bindings {
    match remaining {
      End => break
      Link(binding, rest) => {
        result.push(binding)
        continue rest
      }
    }
  }
  result
}

///|
/// Write reference/binding/definition serial triples into caller-owned storage.
/// Returns the number of links, or -1 without modifying storage if the complete
/// path does not fit or cannot be represented exactly as JavaScript numbers.
/// Validation and copying are linear in path length; neither allocates.
pub fn EventOrigin::write_binding_serials(
  self : EventOrigin,
  target : Array[Double],
  offset : Int32,
  limit : Int32,
) -> Int32 {
  guard offset >= 0 && offset <= target.length() && limit >= 0 else {
    return -1
  }
  let available = (target.length() - offset) / 3
  let epoch = self.atom.epoch()
  let mut count = 0
  let mut remaining = self.bindings
  while remaining is Link(binding, rest) {
    if count == limit ||
      count == available ||
      binding.reference.epoch() != epoch ||
      binding.id.epoch() != epoch ||
      binding.definition.epoch() != epoch ||
      binding.reference.serial() > 9007199254740991L ||
      binding.id.serial() > 9007199254740991L ||
      binding.definition.serial() > 9007199254740991L {
      return -1
    }
    count += 1
    remaining = rest
  }
  remaining = self.bindings
  let mut cursor = offset
  while remaining is Link(binding, rest) {
    target[cursor] = binding.reference.serial().to_double()
    target[cursor + 1] = binding.id.serial().to_double()
    target[cursor + 2] = binding.definition.serial().to_double()
    cursor += 3
    remaining = rest
  }
  count
}

///|
/// Name resolution supplies this witness; lowering never guesses from spelling.
pub struct ResolvedReference[A] {
  priv definition : PatternDoc[A]
  priv binding : ReferenceBinding
}

///|
pub fn[A] ResolvedReference::ResolvedReference(
  definition~ : PatternDoc[A],
  definition_id~ : @identity.DefinitionId,
  reference~ : @identity.ReferenceId,
  binding~ : @identity.ReferenceBindingId,
) -> ResolvedReference[A] raise @identity.StableIdError {
  guard definition_id.epoch() == reference.epoch() &&
    reference.epoch() == binding.epoch() else {
    raise @identity.InvalidId("reference binding spans source epochs")
  }
  { definition, binding: ReferenceBinding(binding, reference, definition_id), }
}

///|
/// Cold compilation policy. Contexts accumulate inner-to-outer while descending.
/// Query callbacks only carry the completed origin; they never extend it.
priv trait DocumentOrigin {
  fn make_origin(
    @identity.PatternNodeId,
    @identity.SourceAtomId?,
    OriginBindings,
  ) -> Self raise PatternDocError
  fn bind_context(@identity.PatternNodeId, ReferenceBinding?, OriginBindings) -> OriginBindings raise PatternDocError
  fn carries_origins() -> Bool
}

///|
impl DocumentOrigin for Unit with fn make_origin(_, _, _) {
  ()
}

///|
impl DocumentOrigin for Unit with fn bind_context(_, _, _) {
  End
}

///|
impl DocumentOrigin for Unit with fn carries_origins() {
  false
}

///|
impl DocumentOrigin for EventOrigin with fn carries_origins() {
  true
}

///|
impl DocumentOrigin for EventOrigin with fn make_origin(node, atom, context) {
  guard atom is Some(atom) else { raise MissingAtomOrigin(node) }
  let mut bindings = End
  for remaining = context {
    match remaining {
      End => break
      Link(binding, rest) => {
        bindings = Link(binding, bindings)
        continue rest
      }
    }
  }
  EventOrigin(atom, bindings~)
}

///|
impl DocumentOrigin for EventOrigin with fn bind_context(node, binding, context) {
  guard binding is Some(binding) else { raise MissingReferenceBinding(node) }
  Link(binding, context)
}

///|
priv struct ScopedValue[A, O] {
  value : A
  scope : PatternNodePath
  origin : O
  mut source_frame : @identity.SourceFrameId?
  mut source_start : Double
  bindings : FixedArray[BusBinding]
}

///|
fn[A, O] ScopedValue::ScopedValue(
  value : A,
  scope : PatternNodePath,
  origin : O,
  source_frame~ : @identity.SourceFrameId? = None,
  source_start~ : Double = -1.0,
  bindings~ : FixedArray[BusBinding] = no_bus_bindings,
) -> ScopedValue[A, O] {
  { value, scope, origin, source_frame, source_start, bindings, }
}

///|
fn[A, O] ScopedValue::remap(
  self : ScopedValue[A, O],
  value : A,
  scope : PatternNodePath,
  bindings~ : FixedArray[BusBinding] = self.bindings,
) -> ScopedValue[A, O] {
  ScopedValue(
    value,
    scope,
    self.origin,
    source_frame=self.source_frame,
    source_start=self.source_start,
    bindings~,
  )
}

///|
fn[A, O] Pat::shift_buses(
  self : Pat[ScopedValue[A, O]],
  offset : Int32,
) -> Pat[ScopedValue[A, O]] {
  self.map_payload_in_place(value => {
    ..value,
    bindings: shift_bus_bindings(value.bindings, offset),
  })
}

///|
fn[A, O] ScopedValue::prepend(
  self : ScopedValue[A, O],
  id : @identity.PatternNodeId,
) -> ScopedValue[A, O] {
  self.remap(self.value, self.scope.prepend(id))
}

///|
/// Pair each event's payload with its projection at the start of the event's
/// fragment (`project_controls`). `buses` must be on this pattern's clock;
/// child bodies share it.
fn[A, O] Pat::with_projected_controls(
  self : Pat[ScopedValue[A, O]],
  buses : Array[ControlBus],
  access : ControlAccess[A],
) -> Pat[(A, ScopedValue[A, O])] {
  self.map_events((value, time) => {
    (
      (access.with_controls)(
        value.value,
        project_controls(
          (access.controls)(value.value),
          value.bindings,
          buses,
          time,
        ),
      ),
      value,
    )
  })
}

///|
/// The payloads as controls leave lowering, at the start of each fragment.
fn[A : WithControls, O] Pat::project_controls(
  self : Pat[ScopedValue[A, O]],
  buses : Array[ControlBus],
) -> Pat[A] {
  self.map_events((value, time) => {
    value.value.with_controls(
      project_controls(value.value.controls(), value.bindings, buses, time),
    )
  })
}

///|
/// Map each payload with its fragment's start time, keeping the pattern's
/// shape and content.
fn[A, B] Pat::map_events(
  self : Pat[A],
  f : (A, @time.Rational) -> B raise QueryError,
) -> Pat[B] {
  if self.body is Silence {
    return make_pat(
      fn(_arc, _out) { () },
      self.metadata.period,
      Silence,
      self.metadata.scope,
      self.metadata.content,
      repeat=self.metadata.repeat,
    )
  }
  let body : PatBody[B] = match self.body {
    Silence => Silence
    Opaque(children) => Opaque(children.map(child => child.map_events(f)))
    Overlay(children) => Overlay(children.map(child => child.map_events(f)))
  }
  let scratch : Array[Event[A]] = []
  make_pat(
    (arc, out) => {
      let base = scratch.length()
      defer scratch.truncate(base)
      self.query_into(arc, scratch)
      let end = scratch.length()
      for i in base..<end {
        let event = scratch[i]
        out.push({
          whole: event.whole,
          part: event.part,
          value: f(event.value, event.part.start),
        })
      }
    },
    self.metadata.period,
    body,
    self.metadata.scope,
    self.metadata.content,
    repeat=self.metadata.repeat,
  )
}

///|
/// Exact lowering creates a fresh ScopedValue for every queried atom, and each
/// transform remaps it. Pure cannot enter that lowering. Capture on those
/// owned query values without another array, event, origin, or option allocation.
/// General lowering skips this operation because Pure may share a cold payload.
fn[A, O] Pat::capture_source_frame(
  self : Pat[ScopedValue[A, O]],
  frame : @identity.SourceFrameId?,
  span : Int64?,
) -> Pat[ScopedValue[A, O]] {
  let body : PatBody[ScopedValue[A, O]] = match self.body {
    Silence => Silence
    Opaque(children) =>
      Opaque(children.map(child => child.capture_source_frame(frame, span)))
    Overlay(children) =>
      Overlay(children.map(child => child.capture_source_frame(frame, span)))
  }
  make_pat(
    (arc, out) => {
      let base = out.length()
      self.query_into(arc, out)
      for i in base..<out.length() {
        let event = out[i]
        event.value.source_frame = frame
        event.value.source_start = match event.whole {
          Some(whole) =>
            match span {
              Some(span) => position(whole.start).within(span)
              None => whole.start.to_double()
            }
          None => -1.0
        }
      }
    },
    self.metadata.period,
    body,
    self.metadata.scope,
    self.metadata.content,
    repeat=self.metadata.repeat,
  )
}

///|
/// An event, its control bindings and its path through the document.
/// The origin type is Unit for untracked documents and EventOrigin for
/// documents lowered with exact source identities.
pub struct SnapshotEvent[A, O] {
  priv event : Event[A]
  priv origin : O
  priv scope : PatternNodePath
  priv source_frame : @identity.SourceFrameId?
  priv source_start : Double
  priv controls : Controls
}

///|
fn[A : WithControls, O] SnapshotEvent::SnapshotEvent(
  event : Event[ScopedValue[A, O]],
  buses : Array[ControlBus],
) -> SnapshotEvent[A, O] raise QueryError {
  let value = event.value
  let controls = Controls::lowered(
    value.value.controls(),
    value.bindings,
    buses,
    event.part.start,
  )
  let payload = if value.bindings.is_empty() {
    value.value
  } else {
    value.value.with_controls(controls.values())
  }
  {
    event: { whole: event.whole, part: event.part, value: payload, },
    origin: event.value.origin,
    scope: event.value.scope,
    source_frame: event.value.source_frame,
    source_start: event.value.source_start,
    controls,
  }
}

///|
/// This event's controls: its values at the onset and the buses they follow
/// while it sounds.
pub fn[A, O] SnapshotEvent::controls(self : SnapshotEvent[A, O]) -> Controls {
  self.controls
}

///|
/// Move both the event and its controls, preserving the authored source frame.
pub fn[A, O] SnapshotEvent::placed(
  self : SnapshotEvent[A, O],
  at : Placement,
) -> SnapshotEvent[A, O] raise QueryError {
  if at.is_identity() {
    return self
  }
  { ..self, event: self.event.placed(at), controls: self.controls.placed(at), }
}

///|
pub fn[A, O] SnapshotEvent::event(self : SnapshotEvent[A, O]) -> Event[A] {
  self.event
}

///|
pub fn[A, O] SnapshotEvent::origin(self : SnapshotEvent[A, O]) -> O {
  self.origin
}

///|
pub fn[A] SnapshotEvent::source_frame(
  self : SnapshotEvent[A, EventOrigin],
) -> @identity.SourceFrameId? {
  self.source_frame
}

///|
pub fn[A] SnapshotEvent::source_start(
  self : SnapshotEvent[A, EventOrigin],
) -> Double {
  self.source_start
}

///|
pub fn[A, O] SnapshotEvent::pattern_node_path(
  self : SnapshotEvent[A, O],
) -> PatternNodePath {
  self.scope
}

///|
pub fn[A, O] SnapshotEvent::pattern_nodes(
  self : SnapshotEvent[A, O],
) -> Array[@identity.PatternNodeId] {
  self.scope.nodes()
}

///|
fn[A] append_reachable_pattern_source_ids(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  result : Array[@identity.PatternNodeId],
  seen : Map[String, Bool],
) -> Unit raise PatternDocError {
  let key = id.value()
  if seen.contains(key) {
    return
  }
  guard nodes.get(key) is Some(entry) else { raise MissingNode(key) }
  seen[key] = true
  result.push(id)
  entry.node.for_each_local_child(child => {
    append_reachable_pattern_source_ids(nodes, child, result, seen)
  })
  match entry.node {
    Reference(definition, _, ..) =>
      append_reachable_pattern_source_ids(
        definition.nodes,
        definition.root,
        result,
        {},
      )
    MergeControl(_, right) | RetriggerControl(_, right, _) =>
      append_reachable_pattern_source_ids(right.nodes, right.root, result, seen)
    MergeValues(_, provided) =>
      for provider_node in provided.nodes {
        if !seen.contains(provider_node.value()) {
          seen[provider_node.value()] = true
          result.push(provider_node)
        }
      }
    _ => ()
  }
}

///|
fn[A] pattern_source_path_for_opaque_children(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  children : Array[@identity.PatternNodeId],
) -> PatternNodePath raise PatternDocError {
  let descendants : Array[@identity.PatternNodeId] = []
  let seen : Map[String, Bool] = Map([])
  seen[id.value()] = true
  for child in children {
    append_reachable_pattern_source_ids(nodes, child, descendants, seen)
  }
  PatternNodePath(id, descendants~)
}

///|
priv struct CompiledEntry[A, O] {
  key : String
  occurrence : Int32
  source : Pat[ScopedValue[A, O]]
}

///|
fn[A, O] CompiledEntry::CompiledEntry(
  key : String,
  source : Pat[ScopedValue[A, O]],
) -> CompiledEntry[A, O] {
  { key, occurrence: 0, source, }
}

///|
/// Document keys always begin with a length. A repeated layer gets its
/// own address without changing the key used to regroup the next overlay.
fn[A, O] CompiledEntry::address(self : CompiledEntry[A, O]) -> String {
  if self.occurrence == 0 {
    self.key
  } else {
    "copy:\{self.occurrence}/\{self.key}"
  }
}

///|
/// One execution kernel; raw events and scoped/origin views are projections.
/// `buses` are in this subtree's local time; event bindings index into them.
priv struct CompiledPattern[A, O] {
  pat : Pat[ScopedValue[A, O]]
  entries : Array[CompiledEntry[A, O]]
  buses : Array[ControlBus]
}

///|
fn[A, O] CompiledPattern::CompiledPattern(
  pat : Pat[ScopedValue[A, O]],
  entries : Array[CompiledEntry[A, O]],
  buses~ : Array[ControlBus] = [],
) -> CompiledPattern[A, O] {
  { pat, entries, buses, }
}

///|
/// Apply an enclosing node's time transform to every bus.
fn[A, O] CompiledPattern::map_buses(
  self : CompiledPattern[A, O],
  f : (BusSignal) -> BusSignal,
) -> CompiledPattern[A, O] {
  { ..self, buses: self.buses.map(bus => bus.map_signal(f)), }
}

///|
/// Renumber this child's bindings after `offset` earlier sibling buses.
fn[A, O] CompiledPattern::shift_buses(
  self : CompiledPattern[A, O],
  offset : Int32,
) -> CompiledPattern[A, O] {
  if offset == 0 || self.buses.is_empty() {
    return self
  }
  CompiledPattern(
    self.pat.shift_buses(offset),
    self.entries.map(entry => {
      ..entry,
      source: entry.source.shift_buses(offset),
    }),
    buses=self.buses,
  )
}

///|
/// Concatenate sibling buses; `wrap(index, signal)` applies the parent's
/// time partition for that child. Returns children with renumbered bindings.
fn[A, O] concat_child_buses(
  children : Array[CompiledPattern[A, O]],
  wrap : (Int32, BusSignal) -> BusSignal,
) -> (Array[CompiledPattern[A, O]], Array[ControlBus]) {
  let buses : Array[ControlBus] = []
  let shifted = children.mapi((index, child) => {
    let offset = buses.length()
    for bus in child.buses {
      buses.push(bus.map_signal(signal => wrap(index, signal)))
    }
    child.shift_buses(offset)
  })
  (shifted, buses)
}

///|
fn[A, O] CompiledPattern::single_material(
  pat : Pat[ScopedValue[A, O]],
  key : String,
) -> CompiledPattern[A, O] {
  CompiledPattern(
    pat,
    pat.entries().map(_ => CompiledEntry("\{key.length()}:\{key}", pat)),
  )
}

///|
fn[A, O] CompiledPattern::transform(
  self : CompiledPattern[A, O],
  f : (Pat[ScopedValue[A, O]]) -> Pat[ScopedValue[A, O]],
) -> CompiledPattern[A, O] {
  CompiledPattern(
    f(self.pat),
    self.entries.map(entry => { ..entry, source: f(entry.source), }),
    buses=self.buses,
  )
}

///|
fn[A, O] opaque_compiled_entries(
  pat : Pat[ScopedValue[A, O]],
  key : String,
) -> Array[CompiledEntry[A, O]] {
  pat
  .entries()
  .map(entry => {
    CompiledEntry("\{key.length()}:\{key}/\{entry.entry_key()}", entry)
  })
}

///|
fn[A, O : DocumentOrigin] lower_pattern_node_cached(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  cache : CompiledCache[A, O],
  controls : CompiledCache[A, Unit],
  token_memo : Map[String, Array[Int64]],
  context : OriginBindings,
) -> CompiledPattern[A, O] raise PatternDocError {
  let token = pattern_node_cache_token_memoized(nodes, id, token_memo)
  match cache.lookup(id, token, context) {
    Some(compiled) => compiled
    None => {
      let compiled = compile_pattern_node(
        nodes, id, cache, controls, token_memo, context,
      )
      cache.store(id, token, context, compiled)
      compiled
    }
  }
}

///|
fn[A, O : DocumentOrigin] compile_pattern_node(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  cache : CompiledCache[A, O],
  controls : CompiledCache[A, Unit],
  token_memo : Map[String, Array[Int64]],
  context : OriginBindings,
) -> CompiledPattern[A, O] raise PatternDocError {
  guard nodes.get(id.value()) is Some(entry) else {
    raise MissingNode(id.value())
  }
  fn lower(
    child : @identity.PatternNodeId,
  ) -> CompiledPattern[A, O] raise PatternDocError {
    lower_pattern_node_cached(
      nodes, child, cache, controls, token_memo, context,
    )
  }
  fn prepend(pat : Pat[ScopedValue[A, O]]) -> Pat[ScopedValue[A, O]] {
    pat.map_payload_in_place(value => value.prepend(id))
  }
  let node_key = entry.entry_key.unwrap_or(id.value())
  let compiled = match entry.node {
    Reference(definition, binding, ..) => {
      let bound_context = O::bind_context(id, binding, context)
      let target = lower_pattern_node_cached(
        definition.nodes,
        definition.root,
        cache,
        controls,
        {},
        bound_context,
      )
      CompiledPattern(
        prepend(target.pat),
        Array::makei(target.entries.length(), index => {
          CompiledEntry(
            "\{node_key.length()}:\{node_key}/member:\{index}",
            prepend(target.entries[index].source),
          )
        }),
        buses=target.buses,
      )
    }
    Continuous(pat, _, _, _) => {
      let origin : O = O::make_origin(id, None, context)
      let path = PatternNodePath(id)
      let source = pat.map_payload(value => ScopedValue(value, path, origin))
      CompiledPattern(source, opaque_compiled_entries(source, node_key))
    }
    Silence => CompiledPattern::single_material(Pat::silence(), node_key)
    Pure(value) => {
      let origin : O = O::make_origin(id, None, context)
      let path = PatternNodePath(id)
      CompiledPattern::single_material(
        Pat::pure(ScopedValue(value, path, origin)),
        node_key,
      )
    }
    Atom(pat, _, atom) => {
      let origin : O = O::make_origin(id, atom, context)
      let path = PatternNodePath(id)
      let source = pat.map_payload(value => ScopedValue(value, path, origin))
      CompiledPattern(source, opaque_compiled_entries(source, node_key))
    }
    Fast(child, scale) => lower(child).retime(id, Fast(scale))
    Slow(child, scale) => lower(child).retime(id, Slow(scale))
    Rev(child) => lower(child).retime(id, Reverse)
    Iter(child, cycles) =>
      match TimeMap::rotate(cycles) {
        Some(map) =>
          lower(child)
          .transform(pat => prepend(pat.iter(cycles)))
          .map_buses(signal => signal.through(map))
        None => lower(child)
      }
    LoopCycle(child, span) => {
      let map = TimeMap::LoopCycles(span)
      lower(child)
      .transform(pat => prepend(pat.loop_cycle(span)))
      .map_buses(signal => signal.through(map))
    }
    Scramble(child, scramble) => {
      let map = TimeMap::ScrambleSlots(scramble)
      lower(child)
      .transform(pat => prepend(pat.scramble(scramble)))
      .map_buses(signal => signal.through(map))
    }
    Ply(child, count) => lower(child).transform(pat => prepend(pat.ply(count)))
    // The map sees the child's controls with their bus values, on the
    // child's clock. Returning them unchanged keeps the own values and their
    // buses; a replaced value becomes the event's own values and follows no
    // bus, since a bus would undo the mapping.
    FilterMap(child, f, access) => {
      let child = lower(child)
      child.transform(pat => {
        pat
        .with_projected_controls(child.buses, access)
        .filter_map_payload(
          pair => {
            let (projected, value) = pair
            f(projected).map(mapped => {
              if physical_equal(mapped, projected) {
                value.prepend(id)
              } else {
                value.remap(
                  mapped,
                  value.scope.prepend(id),
                  bindings=no_bus_bindings,
                )
              }
            })
          },
          "",
        )
      })
    }
    Euclid(child, rhythm) => {
      let child = lower(child)
      let compiled = CompiledPattern::single_material(
        prepend(child.pat.euclid(rhythm)),
        node_key,
      )
      { ..compiled, buses: child.buses, }.map_buses(signal => {
        euclid_slots(rhythm, signal)
      })
    }
    DegradeBy(child, p, seed) =>
      lower(child).transform(pat => prepend(pat.degrade_by(p, seed~)))
    Every(plain_id, n, transformed_id) => {
      let plain = lower(plain_id)
      let transformed = lower(transformed_id)
      let scope = pattern_source_path_for_opaque_children(nodes, id, [
        plain_id, transformed_id,
      ])
      let base = prepend(plain.pat)
      let offset = plain.buses.length()
      let shifted_transformed = if offset == 0 || transformed.buses.is_empty() {
        transformed.pat
      } else {
        transformed.pat.shift_buses(offset)
      }
      let changed = prepend(shifted_transformed).map_payload_in_place(value => {
        value.remap(value.value, scope)
      })
      let pat = every_branch(
        n,
        base,
        changed,
        transformed.pat.entry_signature(),
      )
      let unchanged = base.body is Silence && changed.body is Silence
      let entries = if unchanged {
        plain.entries.map(entry => { ..entry, source: prepend(entry.source), })
      } else {
        [CompiledEntry("\{node_key.length()}:\{node_key}", pat)]
      }
      let buses = if unchanged {
        plain.buses
      } else {
        let merged_buses : Array[ControlBus] = []
        for bus in plain.buses {
          merged_buses.push(bus.map_signal(signal => Every(n, signal, Absent)))
        }
        for bus in transformed.buses {
          merged_buses.push(bus.map_signal(signal => Every(n, Absent, signal)))
        }
        merged_buses
      }
      CompiledPattern(pat, entries, buses~)
    }
    // The transformed branch reads its own copy of each bus. The fixed pan
    // overrides a pan bus.
    Jux(plain_id, transformed_id, access) => {
      let plain = lower(plain_id)
      let transformed = lower(transformed_id)
      let scope = pattern_source_path_for_opaque_children(nodes, id, [
        plain_id, transformed_id,
      ])
      let offset = plain.buses.length()
      let shifted_transformed = if offset == 0 || transformed.buses.is_empty() {
        transformed.pat
      } else {
        transformed.pat.shift_buses(offset)
      }
      let pat = jux_branch(
        plain.pat,
        shifted_transformed,
        (value, pan) => {
          value.remap(
            (access.with_controls)(value.value, pan),
            value.scope,
            bindings=unbind_keys(value.bindings, pan),
          )
        },
        transformed.pat.entry_signature(),
      ).map_payload_in_place(value => value.remap(value.value, scope))
      let buses = plain.buses.copy()
      for bus in transformed.buses {
        buses.push(bus)
      }
      CompiledPattern(pat, opaque_compiled_entries(pat, node_key), buses~)
    }
    // Right-structure control merge: `provider` drives event structure and
    // onset controls while sampling `left`'s sound and keeping `left`'s buses
    // without time-squeezing.
    RetriggerControl(left_id, provider, access) => {
      let left = lower(left_id)
      let right : CompiledPattern[ControlMap, Unit] = lower_pattern_node_cached(
        provider.nodes,
        provider.root,
        CompiledCache(),
        CompiledCache(),
        Map([]),
        End,
      )
      let descendants : Array[@identity.PatternNodeId] = []
      let seen : Map[String, Bool] = Map([(id.value(), true)])
      append_reachable_pattern_source_ids(nodes, left_id, descendants, seen)
      append_reachable_pattern_source_ids(
        provider.nodes,
        provider.root,
        descendants,
        seen,
      )
      let scope = PatternNodePath(id, descendants~)
      let pat = retrigger_with_controls_kernel(
        right.pat.map_payload(v => v.value),
        left.pat,
        (value, controls) => {
          value.remap(
            (access.with_controls)(value.value, controls),
            scope,
            bindings=unbind_keys(value.bindings, controls),
          )
        },
      )
      CompiledPattern(
        pat,
        opaque_compiled_entries(pat, node_key),
        buses=left.buses,
      )
    }
    // One new bus per key the provider sets, after the left side's buses,
    // plus one per inner bus of that key that combines with it: nested
    // `gain` multiplies, and other keys take the outer value where it has one. The merged
    // values come from the buses at the snapshot root, on its clock, so the
    // provider is never queried.
    MergeControl(left_id, provider) => {
      let left = lower(left_id)
      let keys = []
      control_keys(provider.nodes, provider.root, keys)
      let source = signal_source(provider.nodes, provider.root)
      let buses = keys.map(key => {
        let signal = compile_signal(provider.nodes, provider.root, Some(key))
        ControlBus::{ key, signal, source, }
      })
      // Control providers need no primary source atom or reference binding;
      // lowering one only gives the merge's content signature.
      let right : CompiledPattern[ControlMap, Unit] = lower_pattern_node_cached(
        provider.nodes,
        provider.root,
        CompiledCache(),
        CompiledCache(),
        Map([]),
        End,
      )
      // The path names the merge, its left side, and every provider node.
      let descendants : Array[@identity.PatternNodeId] = []
      let seen : Map[String, Bool] = Map([(id.value(), true)])
      append_reachable_pattern_source_ids(nodes, left_id, descendants, seen)
      append_reachable_pattern_source_ids(
        provider.nodes,
        provider.root,
        descendants,
        seen,
      )
      let scope = PatternNodePath(id, descendants~)
      left.merge_controls(buses, right.pat, _ => scope)
    }
    // The left side's buses are unchanged: a value sampled at the onset
    // does not change while the event sounds.
    MergeValues(left_id, provided) => {
      let left = lower(left_id)
      let descendants : Array[@identity.PatternNodeId] = []
      let seen : Map[String, Bool] = Map([(id.value(), true)])
      append_reachable_pattern_source_ids(nodes, left_id, descendants, seen)
      for provider_node in provided.nodes {
        if !seen.contains(provider_node.value()) {
          seen[provider_node.value()] = true
          descendants.push(provider_node)
        }
      }
      let scope = PatternNodePath(id, descendants~)
      let pat = match provided.constant {
        Some(change) =>
          map_at_onset_kernel(left.pat, provided.changes.entry_signature(), value => {
            value.remap(change(value.value), scope)
          })
        None =>
          merge_at_onset_kernel(left.pat, provided.changes, (value, change) => {
            value.remap(change(value.value), scope)
          })
      }
      let entries = pat.entries()
      CompiledPattern(
        pat,
        Array::makei(entries.length(), index => {
          ..left.entries[index],
          source: entries[index],
        }),
        buses=left.buses,
      )
    }
    Sequence(children) =>
      CompiledPattern::sequence(id, node_key, children.map(lower))
    WeightedSequence(children, weights) => {
      let count = children.length()
      let (children, buses) = concat_child_buses(children.map(lower), (
        index,
        signal,
      ) => {
        Mapped(TimeMap::weighted(weights), slot_signals(count, index, signal))
      })
      let pats = children.map(child => child.pat)
      let compiled = CompiledPattern::single_material(
        prepend(sequence_weighted_known(pats, weights)),
        node_key,
      )
      { ..compiled, buses, }
    }
    Stack(children, ..) =>
      CompiledPattern::stack(children.map(lower)).transform(prepend)
  }
  if O::carries_origins() && entry.source_frame is Some(_) {
    let span = compiled.pat.metadata.period.map(period => {
      period.cycles.numerator
    })
    compiled.transform(pat => pat.capture_source_frame(entry.source_frame, span))
  } else {
    compiled
  }
}

///|
/// What one query of the pattern `compile_pattern_node` lowers `id` to may
/// cost (ADR-0039), counting the layers lowering adds. Each rule follows its
/// node's lowering above; change them together.

///|
/// Unified structural view of a `PatternDocNode` for both whole-node cost
/// analysis (`pattern_node_cost`) and culprit attribution (`cost_shares_memo`).
/// Exhaustive matching here guarantees that adding a new `PatternDocNode`
/// variant keeps both passes in sync.
priv enum NodeCostShape[A] {
  Leaf(NodeCost)
  Ref(PatternDoc[A], label~ : String?)
  Silent
  Unary(
    child~ : @identity.PatternNodeId,
    width_scale~ : Double?,
    apply~ : (NodeCost) -> NodeCost,
  )
  Slots(children~ : Array[@identity.PatternNodeId], map~ : TimeMap)
  Stacked(Array[@identity.PatternNodeId], attributable~ : Bool)
  EveryBranch(
    plain~ : @identity.PatternNodeId,
    transformed~ : @identity.PatternNodeId,
  )
  JuxBranch(
    plain~ : @identity.PatternNodeId,
    transformed~ : @identity.PatternNodeId,
  )
}

///|
fn[A] PatternDocNode::cost_shape(self : PatternDocNode[A]) -> NodeCostShape[A] {
  match self {
    Reference(definition, _, label~) => Ref(definition, label~)
    Silence => Silent
    Pure(_) => Leaf(NodeCost::pure())
    Atom(_, _, _) => Leaf(NodeCost::pure().layers(1))
    Continuous(_, _, _, _) =>
      Leaf(
        NodeCost::{
          events: WidthBound::constant(1.0),
          work: WidthBound::constant(2.0),
          depth: 1,
          magnitude: 1.0,
          has_buses: false,
        }.layers(1),
      )
    Fast(c, scale) => {
      let map = TimeMap::scaled(scale)
      Unary(child=c, width_scale=Some(scale.factor().to_double()), apply=cost => {
        map.cost([cost]).layers(2)
      })
    }
    Slow(c, scale) => {
      let map = TimeMap::scaled(scale.inverse())
      Unary(child=c, width_scale=Some(1.0 / scale.factor().to_double()), apply=cost => {
        map.cost([cost]).layers(2)
      })
    }
    Rev(c) =>
      Unary(child=c, width_scale=None, apply=cost => {
        MirrorCycles.cost([cost]).layers(2)
      })
    Iter(c, cycles) =>
      match TimeMap::rotate(cycles) {
        Some(map) =>
          Unary(child=c, width_scale=None, apply=cost => {
            map.cost([cost]).layers(2)
          })
        None => Unary(child=c, width_scale=None, apply=cost => cost)
      }
    LoopCycle(c, span) =>
      Unary(child=c, width_scale=None, apply=cost => {
        TimeMap::LoopCycles(span).cost([cost]).layers(2)
      })
    Scramble(c, scramble) =>
      Unary(child=c, width_scale=None, apply=cost => {
        TimeMap::ScrambleSlots(scramble).cost([cost]).layers(2)
      })
    Ply(c, count) =>
      Unary(child=c, width_scale=None, apply=cost => cost.plied(count).layers(1))
    FilterMap(c, _, _) | DegradeBy(c, _, _) =>
      Unary(child=c, width_scale=None, apply=cost => cost.layers(2))
    Euclid(c, rhythm) =>
      if rhythm.is_silent() {
        Silent
      } else {
        let map = TimeMap::sequence(rhythm.steps())
        Unary(child=c, width_scale=None, apply=cost => {
          map
          .cost(
            Array::makei(rhythm.steps(), i => {
              if rhythm[i] {
                cost
              } else {
                NodeCost::silent()
              }
            }),
          )
          .layers(2)
        })
      }
    MergeControl(c, provider) => {
      let signal = provider.signal_cost()
      Unary(child=c, width_scale=None, apply=cost => cost.merged_control(signal))
    }
    RetriggerControl(c, provider, _) => {
      let trigger = provider.root_cost().layers(1)
      Unary(child=c, width_scale=None, apply=cost => {
        cost.retriggered_by(trigger)
      })
    }
    MergeValues(c, provided) =>
      Unary(child=c, width_scale=None, apply=cost => {
        match provided.constant {
          Some(_) => cost.layers(1)
          None => cost.merged_at_onset(provided.cost)
        }
      })
    Sequence(children) =>
      Slots(children~, map=TimeMap::sequence(children.length()))
    WeightedSequence(children, weights) =>
      Slots(children~, map=TimeMap::weighted(weights))
    Stack(children, attributable~) => Stacked(children, attributable~)
    Every(plain, _, transformed) => EveryBranch(plain~, transformed~)
    Jux(plain, transformed, _) => JuxBranch(plain~, transformed~)
  }
}

///|
/// A child after siblings with buses renumbers its bindings in one more layer
/// (`concat_child_buses` / `CompiledPattern::shift_buses`), only when both an
/// earlier sibling and the child itself carry buses.
fn shift_sibling_costs(costs : Array[NodeCost]) -> Array[NodeCost] {
  let mut earlier_buses = false
  costs.map(cost => {
    let shifted = cost.shifted_if(earlier_buses && cost.has_buses)
    if cost.has_buses {
      earlier_buses = true
    }
    shifted
  })
}

///|
fn every_branch_costs(
  base : NodeCost,
  raw_changed : NodeCost,
) -> (Bool, NodeCost, NodeCost) {
  let shift_changed = base.has_buses && raw_changed.has_buses
  (
    shift_changed,
    base.layers(1),
    raw_changed.shifted_if(shift_changed).layers(2),
  )
}

///|
fn jux_branch_costs(
  base : NodeCost,
  raw_changed : NodeCost,
) -> (Bool, NodeCost, NodeCost) {
  let pan = NodeCost::pure()
  let shift_changed = base.has_buses && raw_changed.has_buses
  (
    shift_changed,
    base.merged_with(pan),
    raw_changed.shifted_if(shift_changed).merged_with(pan),
  )
}

///|
fn[A] pattern_node_cost(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  memo : Map[String, NodeCost],
) -> NodeCost {
  if memo.get(id.value()) is Some(cost) {
    return cost
  }
  // Every constructor adds a node's children before the node.
  guard nodes.get(id.value()) is Some(entry) else {
    abort("pattern document misses node \{id.value()}")
  }
  let child = (child : @identity.PatternNodeId) => {
    pattern_node_cost(nodes, child, memo)
  }
  let cost = match entry.node.cost_shape() {
    Leaf(cost) => cost
    Silent => NodeCost::silent()
    Ref(definition, ..) => definition.root_cost().layers(1)
    Unary(child=c, apply~, ..) => apply(child(c))
    Slots(children~, map~) =>
      map.cost(shift_sibling_costs(children.map(child))).layers(2)
    Stacked(children, ..) =>
      NodeCost::stacked(shift_sibling_costs(children.map(child))).layers(2)
    EveryBranch(plain~, transformed~) => {
      let (_, base, changed) = every_branch_costs(
        child(plain),
        child(transformed),
      )
      base.max_of(changed).per_cycle().layers(1)
    }
    JuxBranch(plain~, transformed~) => {
      let (_, base_panned, changed_panned) = jux_branch_costs(
        child(plain),
        child(transformed),
      )
      (base_panned + changed_panned).layers(2)
    }
  }
  // Tracked lowering captures the source frame in one more layer.
  let cost = cost.shifted_if(entry.source_frame is Some(_))
  memo[id.value()] = cost
  cost
}

///|
/// What one query of the root's lowering costs. Each document computes it
/// once, from its nodes and the costs of the documents they hold.
fn[A] PatternDoc::root_cost(self : PatternDoc[A]) -> NodeCost {
  match self.cost {
    Some(cost) => cost
    None => {
      let cost = pattern_node_cost(self.nodes, self.root, {})
      self.cost = Some(cost)
      cost
    }
  }
}

///|
fn[A] PatternDoc::is_delegatable_wrapper(self : PatternDoc[A]) -> Bool {
  // Follow a direct alias (`let a = b;`) or a stack wrapper (`let mix = a + b;`
  // or `let mix = (a + b).gain(0.8);`) without blaming an innocent motif inside
  // a time-scaled or transformed layer.
  let mut cursor = self.root
  while true {
    guard self.nodes.get(cursor.value()) is Some(entry) else { return false }
    match entry.node {
      Reference(_, _, ..) => return cursor == self.root
      Stack(_, attributable=true) => return true
      Stack(_, attributable=false) => return false
      MergeControl(child, _)
      | RetriggerControl(child, _, _)
      | MergeValues(child, _) => cursor = child
      _ => return false
    }
  }
  false
}

///|
priv struct CostShares(ReadOnlyArray[(CostCulprit, NodeCost)])

///|
fn CostShares::empty() -> CostShares {
  CostShares([])
}

///|
fn CostShares::is_empty(self : CostShares) -> Bool {
  self.0.is_empty()
}

///|
fn CostShares::map_costs(
  self : CostShares,
  f : (NodeCost) -> NodeCost,
) -> CostShares {
  CostShares(
    ReadOnlyArray::from_array(
      [
        for (culprit, cost) in self.0 => (culprit, f(cost))
      ],
    ),
  )
}

///|
fn CostShares::layers(self : CostShares, count : Int32) -> CostShares {
  self.map_costs(c => c.layers(count))
}

///|
fn CostShares::has_named_reference(self : CostShares) -> Bool {
  self.0.iter().any(item => item.0 is Reference(_, ..))
}

///|
fn CostShares::merge(entries : Array[(CostCulprit, NodeCost)]) -> CostShares {
  let merged : Map[CostCulprit, NodeCost] = Map([])
  for (culprit, cost) in entries {
    merged.update(culprit, prev => {
      match prev {
        Some(existing) => Some(existing + cost)
        None => Some(cost)
      }
    })
  }
  CostShares(
    ReadOnlyArray::from_array(
      [
        for culprit, cost in merged => (culprit, cost)
      ],
    ),
  )
}

///|
fn CostShares::max_of(self : CostShares, other : CostShares) -> CostShares {
  let merged : Map[CostCulprit, NodeCost] = Map([])
  for (culprit, cost) in self.0 {
    merged[culprit] = cost
  }
  for (culprit, cost) in other.0 {
    merged.update(culprit, prev => {
      match prev {
        Some(existing) => Some(existing.max_of(cost))
        None => Some(cost)
      }
    })
  }
  CostShares(
    ReadOnlyArray::from_array(
      [
        for culprit, cost in merged => (culprit, cost)
      ],
    ),
  )
}

///|
/// Reattribute anonymous `StackBranch` shares to `parent` while preserving
/// named `Reference` shares, so sibling stacks never collide on branch indices.
fn CostShares::reattribute_anonymous(
  self : CostShares,
  parent : CostCulprit,
) -> CostShares {
  let entries : Array[(CostCulprit, NodeCost)] = [
    for (culprit, cost) in self.0 => {
      match culprit {
        Reference(_, ..) => (culprit, cost)
        StackBranch(_, _) => (parent, cost)
      }
    }
  ]
  CostShares::merge(entries)
}

///|
fn CostShares::evaluate(
  self : CostShares,
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start : Bool,
) -> ReadOnlyArray[(CostCulprit, Double)] {
  let out : Array[(CostCulprit, Double)] = []
  for (culprit, cost) in self.0 {
    // Match `PatternDoc::query_cost`, which wraps `root_cost()` in `.layers(1)`.
    let value = cost.layers(1).metric_value(metric, width, from_cycle_start)
    if value > 0.0 {
      out.push((culprit, value))
    }
  }
  ReadOnlyArray::from_array(out)
}

///|
fn child_shift_flags(
  children : Array[@identity.PatternNodeId],
  memo : Map[String, NodeCost],
) -> Array[Bool] {
  let mut earlier_buses = false
  children.map(c => {
    let has_buses = match memo.get(c.value()) {
      Some(cost) => cost.has_buses
      None => false
    }
    let shift = earlier_buses && has_buses
    if has_buses {
      earlier_buses = true
    }
    shift
  })
}

///|
fn heaviest_index(len : Int32, score_at : (Int32) -> Double?) -> Int32? {
  for i in 0..<len; best = (None : (Int32, Double)?) {
    guard score_at(i) is Some(score) else { continue best }
    match best {
      Some((_, best_score)) if score <= best_score => continue best
      _ => continue Some((i, score))
    }
  } nobreak {
    best.map(pair => pair.0)
  }
}

///|
fn[A] PatternDoc::cost_shares_memo(
  self : PatternDoc[A],
  share_memo : Map[Int64, CostShares],
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start : Bool,
) -> CostShares {
  let nodes = self.nodes
  guard nodes.get(self.root.value()) is Some(root_entry) else {
    return CostShares::empty()
  }
  if share_memo.get(root_entry.generation) is Some(cached) {
    return cached
  }
  let memo : Map[String, NodeCost] = Map([])
  let _ = pattern_node_cost(nodes, self.root, memo)
  fn walk(
    id : @identity.PatternNodeId,
    w : Double,
    delegate : Bool,
  ) -> CostShares {
    guard nodes.get(id.value()) is Some(entry) else {
      return CostShares::empty()
    }
    if delegate && share_memo.get(entry.generation) is Some(cached) {
      return cached
    }
    let raw = match entry.node.cost_shape() {
      Leaf(_) | Silent => CostShares::empty()
      Ref(definition, label~) => {
        let mut resolved = CostShares::empty()
        if delegate && definition.is_delegatable_wrapper() {
          let inner = definition.cost_shares_memo(
            share_memo, metric, w, from_cycle_start,
          )
          // Delegate only when the wrapped definition contains named
          // references; a named stack of anonymous branches (e.g.
          // `let drums = s("bd, sd")`) keeps attribution on its own name.
          if inner.has_named_reference() {
            resolved = inner
              .reattribute_anonymous(Reference(id, label~))
              .layers(1)
          }
        }
        if resolved.is_empty() {
          let ref_cost = definition.root_cost().layers(1)
          if ref_cost.metric_value(metric, w, from_cycle_start) > 0.0 {
            resolved = CostShares([(Reference(id, label~), ref_cost)])
          }
        }
        resolved
      }
      // Under a time-scaling transform (`width_scale is Some(_)`), do not
      // expand nested `Reference` wrappers so DAGs like
      // `let a_i = stack(a_{i-1}, a_{i-1}.fast(2))` stay linear in node count.
      Unary(child=c, width_scale~, apply~) =>
        match width_scale {
          Some(factor) => walk(c, w * factor, false).map_costs(apply)
          None => walk(c, w, delegate).map_costs(apply)
        }
      Slots(children~, map~) => {
        let shifts = child_shift_flags(children, memo)
        fn transform(idx : Int32, cost : NodeCost) -> NodeCost {
          map.slot_cost(idx, cost.shifted_if(shifts[idx])).layers(2)
        }
        match
          heaviest_index(children.length(), i => {
            memo
            .get(children[i].value())
            .map(cost => {
              transform(i, cost).metric_value(metric, w, from_cycle_start)
            })
          }) {
          Some(idx) =>
            walk(children[idx], w, delegate).map_costs(c => transform(idx, c))
          None => CostShares::empty()
        }
      }
      Stacked(children, attributable~) => {
        let shifts = child_shift_flags(children, memo)
        // Propagate inner shares only when they carry named references (or for
        // a single-child stack); nested anonymous stacks collapse onto the
        // outer branch index so sibling anonymous stacks never collide.
        fn keep_inner(child_shares : CostShares) -> Bool {
          child_shares.has_named_reference() ||
          (children.length() == 1 && !child_shares.is_empty())
        }
        match metric {
          Events | Work => {
            let combined : Array[(CostCulprit, NodeCost)] = []
            for i, child_id in children {
              let child_shares = walk(child_id, w, delegate)
              if keep_inner(child_shares) {
                let normalized = if attributable && children.length() > 1 {
                  child_shares.reattribute_anonymous(StackBranch(id, i + 1))
                } else {
                  child_shares
                }
                for (culprit, cost) in normalized.0 {
                  combined.push((culprit, cost.shifted_if(shifts[i])))
                }
              } else if attributable && children.length() > 1 {
                if memo.get(child_id.value()) is Some(cost) &&
                  cost.metric_value(metric, w, from_cycle_start) > 0.0 {
                  combined.push(
                    (StackBranch(id, i + 1), cost.shifted_if(shifts[i])),
                  )
                }
              }
            }
            CostShares::merge(combined).layers(2)
          }
          Depth | Magnitude =>
            match
              heaviest_index(children.length(), i => {
                memo
                .get(children[i].value())
                .map(cost => {
                  cost
                  .shifted_if(shifts[i])
                  .metric_value(metric, w, from_cycle_start)
                })
              }) {
              Some(idx) => {
                let child_shares = walk(children[idx], w, delegate)
                if keep_inner(child_shares) {
                  let normalized = if attributable && children.length() > 1 {
                    child_shares.reattribute_anonymous(StackBranch(id, idx + 1))
                  } else {
                    child_shares
                  }
                  normalized.map_costs(c => c.shifted_if(shifts[idx]).layers(2))
                } else if attributable &&
                  children.length() > 1 &&
                  memo.get(children[idx].value()) is Some(cost) &&
                  cost.metric_value(metric, w, from_cycle_start) > 0.0 {
                  CostShares([
                    (
                      StackBranch(id, idx + 1),
                      cost.shifted_if(shifts[idx]).layers(2),
                    ),
                  ])
                } else {
                  CostShares::empty()
                }
              }
              None => CostShares::empty()
            }
        }
      }
      EveryBranch(plain~, transformed~) => {
        let shift_changed = memo[plain.value()].has_buses &&
          memo[transformed.value()].has_buses
        let base_shares = walk(plain, w, delegate).layers(1)
        let changed_shares = walk(transformed, w, delegate).map_costs(cost => {
          cost.shifted_if(shift_changed).layers(2)
        })
        base_shares
        .max_of(changed_shares)
        .map_costs(cost => cost.per_cycle().layers(1))
      }
      JuxBranch(plain~, transformed~) => {
        let pan = NodeCost::pure()
        let (shift_changed, base_panned, changed_panned) = jux_branch_costs(
          memo[plain.value()],
          memo[transformed.value()],
        )
        match metric {
          Events | Work => {
            let combined : Array[(CostCulprit, NodeCost)] = []
            for (culprit, cost) in walk(plain, w, delegate).0 {
              combined.push((culprit, cost.merged_with(pan)))
            }
            for (culprit, cost) in walk(transformed, w, delegate).0 {
              combined.push(
                (culprit, cost.shifted_if(shift_changed).merged_with(pan)),
              )
            }
            CostShares::merge(combined).layers(2)
          }
          Depth | Magnitude =>
            if changed_panned.metric_value(metric, w, from_cycle_start) >
              base_panned.metric_value(metric, w, from_cycle_start) {
              walk(transformed, w, delegate).map_costs(cost => {
                cost.shifted_if(shift_changed).merged_with(pan).layers(2)
              })
            } else {
              walk(plain, w, delegate).map_costs(cost => {
                cost.merged_with(pan).layers(2)
              })
            }
        }
      }
    }
    let result = if entry.source_frame is Some(_) { raw.layers(1) } else { raw }
    if delegate {
      share_memo[entry.generation] = result
    }
    result
  }
  walk(self.root, width, true)
}

///|
/// Attribute `metric` at query width `width` across named `Reference` nodes and
/// unnamed `Stack` branches in this document. Additive metrics (`Events`, `Work`)
/// sum across `Stack` branches; peak metrics (`Depth`, `Magnitude`) follow the
/// dominant branch. Returns an empty array for unattributed leaf expressions.
pub fn[A] PatternDoc::cost_shares(
  self : PatternDoc[A],
  metric : QueryCostMetric,
  width : Double,
  from_cycle_start~ : Bool = false,
) -> ReadOnlyArray[(CostCulprit, Double)] {
  self
  .cost_shares_memo(Map([]), metric, width, from_cycle_start)
  .evaluate(metric, width, from_cycle_start)
}

///|
/// What one point evaluation of `compile_signal(nodes, id, _)` may cost.
/// Follows `compile_signal` and `BusSignal::eval` directly: a slot map
/// evaluates only the single matching slot, and `source_frame` adds no signal
/// layer.
fn[A] pattern_signal_cost(
  nodes : Map[String, PatternDocEntry[A]],
  id : @identity.PatternNodeId,
  memo : Map[String, SignalCost],
) -> SignalCost {
  if memo.get(id.value()) is Some(cost) {
    return cost
  }
  guard nodes.get(id.value()) is Some(entry) else {
    abort("pattern document misses node \{id.value()}")
  }
  let child = (child : @identity.PatternNodeId) => {
    pattern_signal_cost(nodes, child, memo)
  }
  let cost = match entry.node {
    Reference(definition, _, ..) => definition.signal_cost()
    Continuous(_, _, _, _) | Silence | Pure(_) | Atom(_, _, _) =>
      SignalCost::leaf()
    Fast(c, scale) => child(c).mapped(TimeTransform::Fast(scale).time_map())
    Slow(c, scale) => child(c).mapped(TimeTransform::Slow(scale).time_map())
    Rev(c) => child(c).mapped(MirrorCycles)
    Iter(c, cycles) =>
      match TimeMap::rotate(cycles) {
        Some(map) => child(c).mapped(map)
        None => child(c)
      }
    LoopCycle(c, span) => child(c).mapped(LoopCycles(span))
    Scramble(c, scramble) => child(c).mapped(ScrambleSlots(scramble))
    Ply(c, _) => child(c)
    Euclid(c, rhythm) =>
      if rhythm.is_silent() {
        SignalCost::leaf()
      } else {
        child(c).mapped(TimeMap::sequence(rhythm.steps()))
      }
    Every(plain_id, _, transformed_id) => {
      let plain = child(plain_id)
      let changed = child(transformed_id)
      {
        work: plain.work.max(changed.work) + 1.0,
        depth: plain.depth.max(changed.depth) + 1,
        magnitude: plain.magnitude.max(changed.magnitude),
      }
    }
    Sequence(children) =>
      SignalCost::slots(
        children.map(child),
        TimeMap::sequence(children.length()),
      )
    WeightedSequence(children, weights) =>
      SignalCost::slots(children.map(child), TimeMap::weighted(weights))
    Stack(children, ..) => {
      let mut work = 1.0
      let mut depth = 0
      let mut magnitude = 1.0
      for c in children {
        let part = child(c)
        work += part.work
        depth = depth.max(part.depth)
        magnitude = magnitude.max(part.magnitude)
      }
      { work, depth: depth + 1, magnitude, }
    }
    MergeControl(c, provider) => {
      let inner = child(c)
      let outer = provider.signal_cost()
      {
        work: 2.0 + 3.0 * inner.work + outer.work,
        depth: inner.depth.max(outer.depth) + 2,
        magnitude: inner.magnitude.max(outer.magnitude),
      }
    }
    DegradeBy(c, _, _)
    | FilterMap(c, _, _)
    | Jux(c, _, _)
    | RetriggerControl(c, _, _) => {
      let inner = child(c)
      { ..inner, work: inner.work + 1.0, depth: inner.depth + 1, }
    }
    MergeValues(c, provided) => {
      let inner = child(c)
      match provided.constant {
        Some(_) => { ..inner, work: inner.work + 1.0, depth: inner.depth + 1, }
        None =>
          {
            work: inner.work + provided.cost.work.anywhere + 1.0,
            depth: inner.depth.max(provided.cost.depth) + 1,
            magnitude: inner.magnitude * provided.cost.magnitude,
          }
      }
    }
  }
  memo[id.value()] = cost
  cost
}

///|
/// What one point evaluation of this document compiled as a `BusSignal` costs.
fn[A] PatternDoc::signal_cost(self : PatternDoc[A]) -> SignalCost {
  match self.signal_cost {
    Some(cost) => cost
    None => {
      let cost = pattern_signal_cost(self.nodes, self.root, {})
      self.signal_cost = Some(cost)
      cost
    }
  }
}

///|
priv struct CompiledCacheEntry[A, O] {
  token : Array[Int64]
  context : OriginBindings
  compiled : CompiledPattern[A, O]
}

///|
/// Keep the common single-variant case free of a secondary hash table.
priv struct CompiledCacheVariants[A, O] {
  first : CompiledCacheEntry[A, O]
  mut others : Map[Int32, Array[CompiledCacheEntry[A, O]]]?
}

///|
/// This fingerprint selects a bucket, never establishes origin identity.
/// Lookup still compares the full context, including epochs and binding witnesses.
fn OriginBindings::cache_hash(self : OriginBindings) -> Int32 {
  if self is End {
    return 0
  }
  let hasher = Hasher()
  for remaining = self {
    match remaining {
      End => break
      Link(binding, rest) => {
        hasher.combine_int64(binding.id.serial())
        continue rest
      }
    }
  }
  hasher.finalize()
}

///|
/// Cache for compiled playback and provenance of pattern subtrees.
///
/// Entries are keyed by stable `PatternNodeId`, a recursive private subtree
/// token, and the immutable reference context. The context prevents a definition
/// compiled for one reference use from supplying origins to another use.
/// The subtree token prevents stale hits
/// when callers rebuild unrelated docs or fork divergent edits from the same
/// base with identical stable IDs and revision counters. Every replacement gets
/// a fresh generation, and the token includes every dependency generation.
/// Revision is an editing API value; it adds no discrimination to this key.
priv struct CompiledCache[A, O] {
  entries : Map[String, CompiledCacheVariants[A, O]]
  mut hits : Int32
  mut misses : Int32
}

///|
fn[A, O] CompiledCache::CompiledCache() -> CompiledCache[A, O] {
  { entries: {}, hits: 0, misses: 0, }
}

///|
fn[A, O] CompiledCache::lookup(
  self : CompiledCache[A, O],
  id : @identity.PatternNodeId,
  token : Array[Int64],
  context : OriginBindings,
) -> CompiledPattern[A, O]? {
  match self.entries.get(id.value()) {
    None => {
      self.misses += 1
      None
    }
    Some(variants) => {
      let first = variants.first
      if first.context == context &&
        pattern_cache_token_equal(first.token, token) {
        self.hits += 1
        return Some(first.compiled)
      }
      if variants.others is Some(buckets) {
        if buckets.get(context.cache_hash()) is Some(entries) {
          for entry in entries {
            if entry.context == context &&
              pattern_cache_token_equal(entry.token, token) {
              self.hits += 1
              return Some(entry.compiled)
            }
          }
        }
      }
      self.misses += 1
      None
    }
  }
}

///|
/// Called only after a cache miss; the immutable dependency key is absent.
fn[A, O] CompiledCache::store(
  self : CompiledCache[A, O],
  id : @identity.PatternNodeId,
  token : Array[Int64],
  context : OriginBindings,
  compiled : CompiledPattern[A, O],
) -> Unit {
  let key = id.value()
  let entry = { token: token.copy(), context, compiled, }
  match self.entries.get(key) {
    None => self.entries[key] = { first: entry, others: None, }
    Some(variants) => {
      let buckets = match variants.others {
        Some(buckets) => buckets
        None => {
          let buckets : Map[Int32, Array[CompiledCacheEntry[A, O]]] = Map([])
          variants.others = Some(buckets)
          buckets
        }
      }
      let hash = context.cache_hash()
      match buckets.get(hash) {
        None => buckets[hash] = [entry]
        Some(entries) => entries.push(entry)
      }
    }
  }
}

///|
fn[A, O] CompiledCache::hit_count(self : CompiledCache[A, O]) -> Int32 {
  self.hits
}

///|
fn[A, O] CompiledCache::miss_count(self : CompiledCache[A, O]) -> Int32 {
  self.misses
}

///|
fn[A, O] CompiledCache::entry_count(self : CompiledCache[A, O]) -> Int32 {
  let mut count = 0
  self.entries.each(fn(_, variants) {
    count += 1
    if variants.others is Some(buckets) {
      buckets.each(fn(_, entries) { count += entries.length() })
    }
  })
  count
}

///|
fn[A, O] CompiledCache::reset_stats(self : CompiledCache[A, O]) -> Unit {
  self.hits = 0
  self.misses = 0
}

///|
fn[A, O] CompiledCache::clear(self : CompiledCache[A, O]) -> Unit {
  self.entries.clear()
  self.reset_stats()
}

///|
/// Tracked and untracked specializations never exchange cached payloads.
pub struct PatternLoweringCache[A] {
  priv untracked : CompiledCache[A, Unit]
  priv tracked : CompiledCache[A, EventOrigin]
}

///|
pub fn[A] PatternLoweringCache::PatternLoweringCache() -> PatternLoweringCache[
  A,
] {
  { untracked: CompiledCache(), tracked: CompiledCache(), }
}

///|
pub fn[A] PatternLoweringCache::hit_count(
  self : PatternLoweringCache[A],
) -> Int32 {
  self.untracked.hit_count() + self.tracked.hit_count()
}

///|
pub fn[A] PatternLoweringCache::miss_count(
  self : PatternLoweringCache[A],
) -> Int32 {
  self.untracked.miss_count() + self.tracked.miss_count()
}

///|
pub fn[A] PatternLoweringCache::entry_count(
  self : PatternLoweringCache[A],
) -> Int32 {
  self.untracked.entry_count() + self.tracked.entry_count()
}

///|
pub fn[A] PatternLoweringCache::reset_stats(
  self : PatternLoweringCache[A],
) -> Unit {
  self.untracked.reset_stats()
  self.tracked.reset_stats()
}

///|
pub fn[A] PatternLoweringCache::clear(self : PatternLoweringCache[A]) -> Unit {
  self.untracked.clear()
  self.tracked.clear()
}

///|
/// A lowered document. O records whether lowering retained exact origins.
pub struct PatternSnapshot[A, O] {
  priv root : @identity.PatternNodeId
  priv revision : @identity.Revision
  priv pat : Pat[A]
  priv compiled : CompiledPattern[A, O]
}

///|
fn[A : WithControls, O] PatternSnapshot::PatternSnapshot(
  root : @identity.PatternNodeId,
  revision : @identity.Revision,
  compiled : CompiledPattern[A, O],
) -> PatternSnapshot[A, O] {
  {
    root,
    revision,
    pat: compiled.pat
    .project_controls(compiled.buses)
    .address_entries(compiled.entries.map(entry => entry.address())),
    compiled,
  }
}

///|
pub fn[A, O] PatternSnapshot::root(
  self : PatternSnapshot[A, O],
) -> @identity.PatternNodeId {
  self.root
}

///|
pub fn[A, O] PatternSnapshot::revision(
  self : PatternSnapshot[A, O],
) -> @identity.Revision {
  self.revision
}

///|
/// The plain pattern, with controls projected into the payload.
pub fn[A, O] PatternSnapshot::pat(self : PatternSnapshot[A, O]) -> Pat[A] {
  self.pat
}

///|
/// The document's events with node paths, controls and origin information.
pub fn[A : WithControls, O] PatternSnapshot::query(
  self : PatternSnapshot[A, O],
  arc : @time.Span,
) -> Array[SnapshotEvent[A, O]] raise QueryError {
  self.compiled.pat
  .query(arc)
  .map(event => SnapshotEvent(event, self.compiled.buses))
}

///|
/// Set the one-shot start relative to the material origin. Periodic signals keep their phase.
pub fn[A : WithControls, O] PatternSnapshot::entered(
  self : PatternSnapshot[A, O],
  delay : @time.Rational,
) -> PatternSnapshot[A, O] {
  let compiled = self.compiled
  guard delayed_buses(compiled.buses, delay) is Some(buses) else { return self }
  PatternSnapshot(self.root, self.revision, { ..compiled, buses, })
}

///|
/// `buses` with their one-shot signals `delay` later; `None` when that
/// changes nothing.
fn delayed_buses(
  buses : Array[ControlBus],
  delay : @time.Rational,
) -> Array[ControlBus]? {
  guard buses
    .iter()
    .any(bus => {
      if delay.numerator == 0L {
        bus.signal is Entered(_, _)
      } else {
        bus.signal.repeat().has_once()
      }
    }) else {
    return None
  }
  Some(buses.map(bus => bus.map_signal(signal => signal.delayed(delay))))
}

///|
/// The control signals the authored signal `source` gives this snapshot, one
/// per bus that follows it: the curves the voices it controls follow, in root
/// time. A reused binding or `jux` gives several.
pub fn[A] PatternSnapshot::control_traces(
  self : PatternSnapshot[A, EventOrigin],
  source : @identity.SourceAtomId,
) -> Array[ControlTrace] {
  self.compiled.buses.filter_map(bus => {
    if bus.source == Some(source) {
      Some(ControlTrace(bus.signal))
    } else {
      None
    }
  })
}

///|
/// Erase only origin capability, without compiling or interpreting time again.
pub fn[A] PatternSnapshot::without_origins(
  self : PatternSnapshot[A, EventOrigin],
) -> PatternSnapshot[A, Unit] {
  fn erase_origin(value : ScopedValue[A, EventOrigin]) -> ScopedValue[A, Unit] {
    ScopedValue(
      value.value,
      value.scope,
      (),
      source_frame=value.source_frame,
      source_start=value.source_start,
      bindings=value.bindings,
    )
  }
  {
    root: self.root,
    revision: self.revision,
    pat: self.pat,
    compiled: CompiledPattern(
      self.compiled.pat.map_payload(erase_origin),
      self.compiled.entries.map(entry => {
        key: entry.key,
        occurrence: entry.occurrence,
        source: entry.source.map_payload(erase_origin),
      }),
      buses=self.compiled.buses,
    ),
  }
}

///|
pub fn[A : WithControls] PatternDoc::lower_tracked(
  self : PatternDoc[A],
  cache~ : PatternLoweringCache[A] = PatternLoweringCache(),
) -> PatternSnapshot[A, EventOrigin] raise PatternDocError {
  let compiled = lower_pattern_node_cached(
    self.nodes,
    self.root,
    cache.tracked,
    cache.untracked,
    {},
    End,
  )
  PatternSnapshot(self.root, self.revision, compiled)
}

///|
/// A value written once in the source. `content` describes it, as for
/// `Pat::pure`. Without `source_atom` the value has no exact origin.
pub fn[A] PatternDoc::atom(
  id~ : @identity.PatternNodeId,
  source_atom? : @identity.SourceAtomId,
  value~ : A,
  content~ : String = "",
  entry_key? : String,
) -> PatternDoc[A] {
  PatternDoc(
    root=id,
    revision=@identity.Revision::zero(),
    nodes=singleton_pattern_nodes(
      id,
      Atom(Pat::pure(value, content~), value, source_atom),
      entry_key?,
    ),
  )
}

///|
/// Use the canonical control constructor's signature; source IDs never enter it.
/// Without `source_atom` the control has no exact origin.
pub fn PatternDoc::control_atom(
  id~ : @identity.PatternNodeId,
  source_atom? : @identity.SourceAtomId,
  key~ : @control.Control,
  value~ : Double,
) -> PatternDoc[ControlMap] {
  PatternDoc(
    root=id,
    revision=@identity.Revision::zero(),
    nodes=singleton_pattern_nodes(
      id,
      Atom(control(key, value), ControlMap::single(key, value), source_atom),
    ),
  )
}

///|
/// Build a binding-tracked reference node. Pass `label` to carry a human-readable
/// binding name for `cost_shares` diagnostics.
pub fn[A] PatternDoc::reference_with_binding(
  id~ : @identity.PatternNodeId,
  resolved_reference~ : ResolvedReference[A],
  label? : String,
  entry_key? : String,
) -> PatternDoc[A] {
  PatternDoc(
    root=id,
    revision=resolved_reference.definition.revision,
    nodes=singleton_pattern_nodes(
      id,
      Reference(
        resolved_reference.definition,
        Some(resolved_reference.binding),
        label~,
      ),
      entry_key?,
    ),
  )
}

///|
/// Identity-bearing pattern authoring document.
///
/// `PatternDoc[A]` is an immutable authoring layer above the runtime `Pat`
/// closure model. Node storage is private so future incremental lowering can
/// cache by stable node identity and revision without exposing storage shape.
pub struct PatternDoc[A] {
  priv root : @identity.PatternNodeId
  priv revision : @identity.Revision
  priv incr_revision : @types.Revision
  priv nodes : Map[String, PatternDocEntry[A]]
  /// What one query of the root's lowering costs, once something asks
  /// (ADR-0039). The document never changes, so neither does its cost.
  priv mut cost : NodeCost?
  /// What one point evaluation of the root as a `BusSignal` costs, once
  /// something asks.
  priv mut signal_cost : SignalCost?
}

///|
let pattern_doc_incr_revision : Ref[@types.Revision] = Ref(
  @types.Revision::initial(),
)

///|
fn next_pattern_doc_incr_revision() -> @types.Revision {
  let next = pattern_doc_incr_revision.val.next()
  pattern_doc_incr_revision.val = next
  next
}

///|
fn[A] PatternDoc::PatternDoc(
  root~ : @identity.PatternNodeId,
  revision~ : @identity.Revision,
  nodes~ : Map[String, PatternDocEntry[A]],
) -> PatternDoc[A] {
  {
    root,
    revision,
    incr_revision: next_pattern_doc_incr_revision(),
    nodes,
    cost: None,
    signal_cost: None,
  }
}

///|
/// A continuous control `key = f(time)`. The exact cycle, phase and side
/// of each boundary reach the function together as a `SignalTime`.
/// Queried as a pattern, it is sampled at each query arc's start; its bus
/// evaluates `f` at exact time, and `rev` reads limits from below. `period` is
/// the cycles after which `f` repeats, when it does; `ControlTrace::period`
/// reads it. `source` is the authored signal it compiles, by which
/// `PatternSnapshot::control_traces` finds the buses it provides
/// and which they report as `Controls::signal_source`.
/// `signature` names `f`: two signals with the same key and signature must
/// compute the same function. A live edit keeps a material whose content,
/// signatures included, is unchanged.
pub fn PatternDoc::continuous(
  id~ : @identity.PatternNodeId,
  key~ : @control.Control,
  f~ : (SignalTime) -> Double,
  signature~ : String,
  period~ : Period? = None,
  source~ : @identity.SourceAtomId? = None,
) -> PatternDoc[ControlMap] {
  PatternDoc(
    root=id,
    revision=@identity.Revision::zero(),
    nodes=singleton_pattern_nodes(
      id,
      Continuous(
        signal_pattern(key, f, "continuous", signature, {
          settles: Already,
          then: Continuation::of(period),
        }),
        key,
        Continuous(f, period),
        source,
      ),
    ),
  )
}

///|
/// `continuous(key, f)` with content `kind` and `signature`.
fn signal_pattern(
  key : @control.Control,
  f : (SignalTime) -> Double,
  kind : String,
  signature : String,
  repeat : Repeat,
) -> Pat[ControlMap] {
  let pat = continuous(key, f)
  let name = content_name(key)
  make_pat(
    pat.append,
    pat.metadata.period,
    pat.body,
    pat.metadata.scope,
    transformed_signature("\{kind}:\{name.length()}:\{name}", signature),
    repeat~,
  )
}

///|
/// A one-shot control `key = f(cycles since its material entered)`. A live
/// edit's replacement and a newly added material start it at their entry
/// (ADR-0025); a song section starts it at the section's start. Queried as
/// a pattern, it samples `f` at each query arc's start. `duration` is the cycles after entry
/// when `f` finishes changing and holds its end value, when finite (defaulting
/// to 1 cycle); `ControlTrace::change_end` reads it.
/// `signature` and `source` are as for `PatternDoc::continuous`.
pub fn PatternDoc::once(
  id~ : @identity.PatternNodeId,
  key~ : @control.Control,
  f~ : (SignalTime) -> Double,
  signature~ : String,
  duration~ : @time.Rational? = Some(@time.Rational::from_int(1)),
  source~ : @identity.SourceAtomId? = None,
) -> PatternDoc[ControlMap] {
  PatternDoc(
    root=id,
    revision=@identity.Revision::zero(),
    nodes=singleton_pattern_nodes(
      id,
      Continuous(
        signal_pattern(key, f, "once", signature, {
          ..Repeat::steady(),
          settles: duration.map_or(Never, e => At(e)),
        }),
        key,
        Once(f, duration),
        source,
      ),
    ),
  )
}

///|
pub fn[A] PatternDoc::silence(
  id~ : @identity.PatternNodeId,
  entry_key? : String,
) -> PatternDoc[A] {
  PatternDoc(
    root=id,
    revision=@identity.Revision::zero(),
    nodes=singleton_pattern_nodes(id, Silence, entry_key?),
  )
}

///|
pub fn[A] PatternDoc::pure(
  id~ : @identity.PatternNodeId,
  value~ : A,
) -> PatternDoc[A] {
  PatternDoc(
    root=id,
    revision=@identity.Revision::zero(),
    nodes=singleton_pattern_nodes(id, Pure(value)),
  )
}

///|
pub fn[A] PatternDoc::root(self : PatternDoc[A]) -> @identity.PatternNodeId {
  self.root
}

///|
pub fn[A] PatternDoc::revision(self : PatternDoc[A]) -> @identity.Revision {
  self.revision
}

///|
/// `PatternDoc[A]` participates in incr's backdate-aware acceptance
/// (`@incr.AcceptedDerived::accepted_memo`) through its
/// `@identity.Revision` content stamp. `PatternDoc[A]` is not `Eq` (it carries
/// closure fields), so `backdate_equal` below compares that full stamp.
///
/// incr's closed `Revision` is an independent monotonic creation stamp.
/// Semantic equality remains governed by `backdate_equal`, so reparsing an
/// unchanged document can backdate to the previously accepted value.
pub impl[A] @types.HasChangedAt for PatternDoc[A] with fn changed_at(self) -> @types.Revision {
  self.incr_revision
}

///|
/// Compare the full 2-D `@identity.Revision` (`value` AND `fingerprint`) via
/// its derived `Eq`, so two content-distinct docs that happen to collide on
/// `value` are still treated as changed. This is the load-bearing acceptance
/// predicate used by `accepted_memo`.
pub impl[A] @types.BackdateEq for PatternDoc[A] with fn backdate_equal(
  self,
  other,
) -> Bool {
  self.revision == other.revision
}

///|
pub fn[A] PatternDoc::node_count(self : PatternDoc[A]) -> Int32 {
  self.nodes.length()
}

///|
pub fn[A] PatternDoc::contains_node(
  self : PatternDoc[A],
  id : @identity.PatternNodeId,
) -> Bool {
  self.nodes.contains(id.value())
}

///|
pub fn[A] PatternDoc::subdoc(
  self : PatternDoc[A],
  root~ : @identity.PatternNodeId,
) -> PatternDoc[A] raise PatternDocError {
  let nodes : Map[String, PatternDocEntry[A]] = Map([])
  copy_reachable_pattern_nodes(self.nodes, root, nodes)
  PatternDoc(root~, revision=pattern_node_revision(nodes, root), nodes~)
}

///|
pub fn[A] PatternDoc::node_revision(
  self : PatternDoc[A],
  id : @identity.PatternNodeId,
) -> @identity.Revision raise PatternDocError {
  pattern_node_revision(self.nodes, id)
}

///|
pub fn[A : WithControls] PatternDoc::lower(
  self : PatternDoc[A],
) -> PatternSnapshot[A, Unit] raise PatternDocError {
  self.lower_with_cache(PatternLoweringCache())
}

///|
/// The document's values in time, without origins or controls: lowering
/// before `lower` projects controls into payloads.
fn[A] PatternDoc::values(self : PatternDoc[A]) -> Pat[A] raise PatternDocError {
  let compiled : CompiledPattern[A, Unit] = lower_pattern_node_cached(
    self.nodes,
    self.root,
    CompiledCache(),
    CompiledCache(),
    {},
    End,
  )
  compiled.pat.map_payload(value => value.value)
}

///|
/// Project the onsets of a full repetition, when it can be established
/// within the caller's budget. A loop clock alone cannot establish that
/// values repeat. For example, degradation can choose differently each lap.
#internal(composition)
fn[A] PatternDoc::project_repeating_onsets(
  self : PatternDoc[A],
  pat : Pat[A],
  within~ : (QueryCost) -> Bool,
) -> Array[A]? {
  guard pat.metadata.repeat.from_start() is Some(period) else { return None }
  let length = period.cycles()
  guard within(self.query_cost(length.to_double(), from_cycle_start=true)) else {
    return None
  }
  let arc = @time.Span(@time.Rational::from_int(0), length)
  let events = pat.query(arc) catch { TimeOverflow => return None }
  // Rotations and cycle switches also return sustained fragments.
  Some(
    [
      for event in events if query_contains_onset(event, arc, arc) => {
        event.value
      }
    ],
  )
}

///|
pub fn[A] PatternDoc::repeating_onsets(
  self : PatternDoc[A],
  within~ : (QueryCost) -> Bool,
) -> Array[A]? raise PatternDocError {
  guard within(self.query_cost(0.0)) else { return None }
  self.project_repeating_onsets(self.values(), within~)
}

///|
/// Project the onsets of a full repetition with controls lowered into each
/// payload, when periodicity can be established within the caller's budget.
pub fn[A : WithControls] PatternDoc::repeating_controlled_onsets(
  self : PatternDoc[A],
  within~ : (QueryCost) -> Bool,
) -> Array[A]? raise PatternDocError {
  guard within(self.query_cost(0.0)) else { return None }
  self.project_repeating_onsets(self.lower().pat(), within~)
}

///|
pub fn[A : WithControls] PatternDoc::lower_with_cache(
  self : PatternDoc[A],
  cache : PatternLoweringCache[A],
) -> PatternSnapshot[A, Unit] raise PatternDocError {
  let compiled = lower_pattern_node_cached(
    self.nodes,
    self.root,
    cache.untracked,
    cache.untracked,
    {},
    End,
  )
  PatternSnapshot(self.root, self.revision, compiled)
}

///|
pub fn[A] PatternDoc::with_root(
  self : PatternDoc[A],
  root~ : @identity.PatternNodeId,
) -> PatternDoc[A] raise PatternDocError {
  if !self.nodes.contains(root.value()) {
    raise MissingNode(root.value())
  }
  PatternDoc(
    root~,
    revision=self.revision.next(),
    nodes=copy_pattern_nodes(self.nodes),
  )
}

///|
pub fn[A] PatternDoc::replace_with_silence(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  replace_pattern_node(nodes, id, Silence)
  PatternDoc(root=self.root, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::replace_with_pure(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  value~ : A,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  replace_pattern_node(nodes, id, Pure(value))
  PatternDoc(root=self.root, revision=self.revision.next(), nodes~)
}

///|
/// Capture source-local coordinates before enclosing musical transformations.
/// This does not change the pattern's timing, material keys, or musical values.
pub fn[A] PatternDoc::with_source_frame(
  self : PatternDoc[A],
  frame~ : @identity.SourceFrameId,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  guard nodes.get(self.root.value()) is Some(entry) else {
    raise MissingNode(self.root.value())
  }
  nodes[self.root.value()] = {
    generation: next_pattern_node_generation(),
    revision: entry.revision.next(),
    node: entry.node,
    source_frame: Some(frame),
    entry_key: entry.entry_key,
  }
  PatternDoc(root=self.root, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::fast(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  factor~ : TimeScale,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    Fast(self.root, factor),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::slow(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  factor~ : TimeScale,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    Slow(self.root, factor),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::rev(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(nodes, id, Rev(self.root), revision=self.revision.next())
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::iter(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  cycles~ : @time.CycleCount,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    Iter(self.root, cycles),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::loop_cycle(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  span~ : @time.CycleLoop,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    LoopCycle(self.root, span),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::scramble(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  scramble~ : Scramble,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    Scramble(self.root, scramble),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::ply(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  count~ : PlyCount,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    Ply(self.root, count),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A : WithControls] PatternDoc::filter_map(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  f~ : (A) -> A?,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    FilterMap(self.root, f, ControlAccess::of()),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::euclid(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  rhythm~ : @rhythm.Rhythm,
  entry_key? : String,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    Euclid(self.root, rhythm),
    revision=self.revision.next(),
    entry_key?,
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::degrade_by(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  p~ : Probability,
  seed~ : Int32 = 42,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  insert_pattern_node(
    nodes,
    id,
    DegradeBy(self.root, p, seed),
    revision=self.revision.next(),
  )
  PatternDoc(root=id, revision=self.revision.next(), nodes~)
}

///|
pub fn[A] PatternDoc::every(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  n~ : @time.CycleCount,
  transformed~ : PatternDoc[A],
  entry_key? : String,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  merge_shared_pattern_nodes(nodes, transformed.nodes)
  let revision = self.revision.combine(transformed.revision).next()
  insert_pattern_node(
    nodes,
    id,
    Every(self.root, n, transformed.root),
    revision~,
    entry_key?,
  )
  PatternDoc(root=id, revision~, nodes~)
}

///|
pub fn[A : WithControls] PatternDoc::jux(
  self : PatternDoc[A],
  id~ : @identity.PatternNodeId,
  transformed~ : PatternDoc[A],
  entry_key? : String,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(self.nodes)
  merge_shared_pattern_nodes(nodes, transformed.nodes)
  let revision = self.revision.combine(transformed.revision).next()
  insert_pattern_node(
    nodes,
    id,
    Jux(self.root, transformed.root, ControlAccess::of()),
    revision~,
    entry_key?,
  )
  PatternDoc(root=id, revision~, nodes~)
}

///|
/// Merge each control `right` sets into the overlapping events of `left`.
/// The controls follow `right` while a note sounds (ADR-0019).
pub fn[A] PatternDoc::merge_control(
  id~ : @identity.PatternNodeId,
  left~ : PatternDoc[A],
  right~ : PatternDoc[ControlMap],
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(left.nodes)
  let revision = left.revision.combine(right.revision).next()
  insert_pattern_node(nodes, id, MergeControl(left.root, right), revision~)
  PatternDoc(root=id, revision~, nodes~)
}

///|
/// Right-structure control merge: `right` drives event timing (onsets,
/// durations, rests) and supplies onset controls, while `left` supplies the
/// sounding values at each onset and keeps its own control buses without
/// time-squeezing.
pub fn[A : WithControls] PatternDoc::merge_control_right(
  id~ : @identity.PatternNodeId,
  left~ : PatternDoc[A],
  right~ : PatternDoc[ControlMap],
  entry_key? : String,
) -> PatternDoc[A] raise PatternDocError {
  let nodes = copy_pattern_nodes(left.nodes)
  let revision = left.revision.combine(right.revision).next()
  insert_pattern_node(
    nodes,
    id,
    RetriggerControl(left.root, right, ControlAccess::of()),
    revision~,
    entry_key?,
  )
  PatternDoc(root=id, revision~, nodes~)
}

///|
fn[B] constant_doc_value(doc : PatternDoc[B]) -> B? {
  let mut current = doc
  let mut remaining = 64
  while remaining > 0 {
    remaining -= 1
    match current.nodes.get(current.root.value()) {
      Some({ node: Pure(value), .. }) | Some({ node: Atom(_, value, _), .. }) =>
        return Some(value)
      Some({ node: Reference(definition, _, ..), .. }) => current = definition
      _ => return None
    }
  }
  None
}

///|
/// Give each event of `left` the value `right` has at its onset, through
/// `apply`. The value holds while the event sounds: it derives no bus.
pub fn[A, B] PatternDoc::merge_values(
  id~ : @identity.PatternNodeId,
  left~ : PatternDoc[A],
  right~ : PatternDoc[B],
  apply~ : (A, B) -> A,
) -> PatternDoc[A] raise PatternDocError {
  let provider_nodes = []
  append_reachable_pattern_source_ids(right.nodes, right.root, provider_nodes, {})
  let constant = constant_doc_value(right).map(value => {
    (a : A) => apply(a, value)
  })
  let provided = {
    changes: right.values().map_payload(value => (a : A) => apply(a, value)),
    constant,
    nodes: provider_nodes,
    revision: right.revision,
    cache_token: pattern_node_cache_token_memoized(right.nodes, right.root, {}),
    // `values` and `changes` each map the provider's events.
    cost: right.root_cost().layers(2),
  }
  let nodes = copy_pattern_nodes(left.nodes)
  let revision = left.revision.combine(right.revision).next()
  insert_pattern_node(nodes, id, MergeValues(left.root, provided), revision~)
  PatternDoc(root=id, revision~, nodes~)
}

///|
pub fn[A] PatternDoc::sequence(
  id~ : @identity.PatternNodeId,
  docs~ : Array[PatternDoc[A]],
  entry_key? : String,
) -> PatternDoc[A] raise PatternDocError {
  if docs.is_empty() {
    raise EmptyPatternDocs
  }
  let nodes : Map[String, PatternDocEntry[A]] = Map([])
  for doc in docs {
    merge_shared_pattern_nodes(nodes, doc.nodes)
  }
  let children = docs.map(doc => doc.root)
  let revision = aggregate_pattern_revision(docs)
  insert_pattern_node(nodes, id, Sequence(children), revision~, entry_key?)
  PatternDoc(root=id, revision~, nodes~)
}

///|
pub fn[A] PatternDoc::sequence_weighted(
  id~ : @identity.PatternNodeId,
  slots~ : WeightedSlots[PatternDoc[A]],
  entry_key? : String,
) -> PatternDoc[A] raise PatternDocError {
  let docs = slots.members
  let nodes : Map[String, PatternDocEntry[A]] = Map([])
  for doc in docs {
    merge_shared_pattern_nodes(nodes, doc.nodes)
  }
  let children = docs.map(doc => doc.root)
  let revision = aggregate_pattern_revision(docs)
  insert_pattern_node(
    nodes,
    id,
    WeightedSequence(children, slots.weights.copy()),
    revision~,
    entry_key?,
  )
  PatternDoc(root=id, revision~, nodes~)
}

///|
/// Layer `docs` simultaneously. Set `attributable=false` for internal stacks
/// (such as expanded chord voicings) that should not emit `StackBranch` culprits
/// or delegate attribution in `cost_shares`.
pub fn[A] PatternDoc::stack(
  id~ : @identity.PatternNodeId,
  docs~ : Array[PatternDoc[A]],
  attributable~ : Bool = true,
) -> PatternDoc[A] raise PatternDocError {
  if docs.is_empty() {
    raise EmptyPatternDocs
  }
  let nodes : Map[String, PatternDocEntry[A]] = Map([])
  for doc in docs {
    merge_shared_pattern_nodes(nodes, doc.nodes)
  }
  let children = docs.map(doc => doc.root)
  let revision = aggregate_pattern_revision(docs)
  insert_pattern_node(nodes, id, Stack(children, attributable~), revision~)
  PatternDoc(root=id, revision~, nodes~)
}

///|
/// A use-site node referencing an immutable definition document. The definition
/// keeps its own node identities; combining uses does not duplicate its nodes.
/// References cannot form cycles because construction only accepts existing
/// immutable documents. Pass `label` to carry a human-readable binding name for
/// `cost_shares` diagnostics.
pub fn[A] PatternDoc::reference(
  id~ : @identity.PatternNodeId,
  definition~ : PatternDoc[A],
  label? : String,
  entry_key? : String,
) -> PatternDoc[A] {
  PatternDoc(
    root=id,
    revision=definition.revision,
    nodes=singleton_pattern_nodes(
      id,
      Reference(definition, None, label~),
      entry_key?,
    ),
  )
}

///|
/// Inspect the definition at a reference use site without losing its structure.
pub fn[A] PatternDoc::referenced_definition(
  self : PatternDoc[A],
  id : @identity.PatternNodeId,
) -> PatternDoc[A]? {
  match self.nodes.get(id.value()) {
    Some({ node: Reference(definition, _, ..), .. }) => Some(definition)
    _ => None
  }
}

///|
pub extend PatternDoc with @types.BackdateEq::{backdate_equal}

///|
pub extend PatternDoc with @types.HasChangedAt::{changed_at}

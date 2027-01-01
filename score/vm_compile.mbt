///|
priv struct ScoreCompiler {
  instructions : Array[Instruction]
  children : Array[InstructionId]
  cumulative_weights : Array[Int32]
  sounds : Array[@palette.Sound]
  control_keys : Array[@control.Control]
  control_index : Map[@control.Control, ControlSlot]
  buses : Array[SignalBus]
  atoms : Array[@identity.SourceAtomId]
  references : Array[ReferenceAnchor]
  expr_memo : Map[PatternExpr, InstructionId]
  seed_memo : Map[PatternExpr, @identity.ContentSeed]
  anchors : SourceAnchors?
  silence_id : InstructionId
}

///|
fn ScoreCompiler::ScoreCompiler(anchors : SourceAnchors?) -> ScoreCompiler {
  {
    instructions: [Silence],
    children: [],
    cumulative_weights: [],
    sounds: [],
    control_keys: [],
    control_index: Map([]),
    buses: [],
    atoms: [],
    references: [],
    expr_memo: Map([]),
    seed_memo: Map([]),
    anchors,
    silence_id: InstructionId(0),
  }
}

///|
fn ScoreCompiler::is_silence(self : ScoreCompiler, id : InstructionId) -> Bool {
  self.instructions[id.0] is Silence
}

///|
fn ScoreCompiler::emit(
  self : ScoreCompiler,
  instruction : Instruction,
) -> InstructionId {
  let id = InstructionId(self.instructions.length())
  self.instructions.push(instruction)
  id
}

///|
fn ScoreCompiler::intern_sound(
  self : ScoreCompiler,
  sound : @palette.Sound,
) -> SoundId {
  for index in 0..<self.sounds.length() {
    if self.sounds[index] == sound {
      return SoundId(index)
    }
  }
  let id = SoundId(self.sounds.length())
  self.sounds.push(sound)
  id
}

///|
fn ScoreCompiler::intern_control(
  self : ScoreCompiler,
  key : @control.Control,
) -> ControlSlot raise VmCompileError {
  match self.control_index.get(key) {
    Some(slot) => slot
    None => {
      let id = self.control_keys.length()
      if id >= MAX_VM_CONTROLS {
        raise ControlLimitExceeded(id + 1)
      }
      let slot = ControlSlot(id)
      self.control_keys.push(key)
      self.control_index[key] = slot
      slot
    }
  }
}

///|
fn ScoreCompiler::intern_atom(
  self : ScoreCompiler,
  atom : @identity.SourceAtomId?,
) -> AtomId {
  match atom {
    None => AtomId::none()
    Some(id) => {
      let index = AtomId(self.atoms.length())
      self.atoms.push(id)
      index
    }
  }
}

///|
fn ScoreCompiler::push_children(
  self : ScoreCompiler,
  ids : Array[InstructionId],
) -> Int32 {
  let start = self.children.length()
  for id in ids {
    self.children.push(id)
  }
  start
}

///|
fn ScoreCompiler::push_cumulative_weights(
  self : ScoreCompiler,
  slot_weights : ArrayView[Int32],
) -> (Int32, Int32) {
  let weight_start = self.cumulative_weights.length()
  let mut running = 0
  for weight in slot_weights {
    running += weight
    self.cumulative_weights.push(running)
  }
  (weight_start, running)
}

///|
/// Emit an `Affine` instruction (`child_t = factor * t - offset`), absorbing
/// `Silence`, eliding identity transforms, and fusing adjacent `Affine` layers
/// into a single instruction with a precomputed reciprocal.
fn ScoreCompiler::emit_affine(
  self : ScoreCompiler,
  child : InstructionId,
  factor : @time.Rational,
  offset : @time.Rational,
) -> InstructionId {
  if self.is_silence(child) ||
    (factor == @time.Rational::one() && offset.is_zero()) {
    return child
  }
  if self.instructions[child.0]
    is Affine(child=inner, factor=inner_factor, offset=inner_offset, ..) {
    let merged : (@time.Rational, @time.Rational)? = Some(
      (
        inner_factor.mul_checked(factor),
        inner_factor.mul_checked(offset).add_checked(inner_offset),
      ),
    ) catch {
      _ => None
    }
    if merged is Some((merged_factor, merged_offset)) {
      if merged_factor == @time.Rational::one() && merged_offset.is_zero() {
        return inner
      }
      return self.emit(
        Affine(
          child=inner,
          factor=merged_factor,
          inverse=merged_factor.reciprocal(),
          offset=merged_offset,
        ),
      )
    }
  }
  self.emit(Affine(child~, factor~, inverse=factor.reciprocal(), offset~))
}

///|
/// Emit a flattened `Stack`, dropping `Silence` layers and collapsing nested
/// `Stack` instructions while preserving exact left-to-right event order.
fn ScoreCompiler::emit_stack(
  self : ScoreCompiler,
  items : Array[InstructionId],
) -> InstructionId {
  let flat : Array[InstructionId] = []
  for id in items {
    match self.instructions[id.0] {
      Silence => ()
      Stack(start~, count~) =>
        for offset in 0..<count {
          flat.push(self.children[start + offset])
        }
      _ => flat.push(id)
    }
  }
  match flat {
    [] => self.silence_id
    [only] => only
    _ => {
      let start = self.push_children(flat)
      self.emit(Stack(start~, count=flat.length()))
    }
  }
}

///|
fn[N] ScoreCompiler::compile_structure(
  self : ScoreCompiler,
  structure : PatternStructure[N],
  compile_child : (N) -> InstructionId raise VmCompileError,
  seed_child : (N) -> @identity.ContentSeed,
) -> InstructionId raise VmCompileError {
  match structure {
    Silence => self.silence_id
    Sequence(items) => {
      let count = items.length()
      if count == 0 {
        self.silence_id
      } else {
        let ids : Array[InstructionId] = []
        let mut all_silent = true
        for item in items {
          let id = compile_child(item)
          if !self.is_silence(id) {
            all_silent = false
          }
          ids.push(id)
        }
        if all_silent {
          self.silence_id
        } else {
          let start = self.push_children(ids)
          self.emit(Sequence(start~, count~))
        }
      }
    }
    Stack(items) => {
      let ids : Array[InstructionId] = []
      for item in items {
        ids.push(compile_child(item))
      }
      self.emit_stack(ids)
    }
    Weighted(slots) => {
      let members = slots.members()
      let slot_weights = slots.weights()
      let count = members.length()
      if count == 0 {
        self.silence_id
      } else {
        let ids : Array[InstructionId] = []
        let mut all_silent = true
        let mut uniform_weights = true
        let first_weight = slot_weights[0]
        for index in 0..<count {
          let id = compile_child(members[index])
          if !self.is_silence(id) {
            all_silent = false
          }
          if slot_weights[index] != first_weight {
            uniform_weights = false
          }
          ids.push(id)
        }
        if all_silent {
          self.silence_id
        } else if uniform_weights {
          let start = self.push_children(ids)
          self.emit(Sequence(start~, count~))
        } else {
          let start = self.push_children(ids)
          let (weight_start, total_weight) = self.push_cumulative_weights(
            slot_weights[:],
          )
          self.emit(Weighted(start~, weight_start~, count~, total_weight~))
        }
      }
    }
    Turns({ parts, cycles, lap, }) => {
      let ids : Array[InstructionId] = []
      for part in parts {
        ids.push(compile_child(part))
      }
      if ids.all(id => self.is_silence(id)) {
        self.silence_id
      } else {
        let start = self.push_children(ids)
        let weights = cycles.iter().map(cycles => cycles.count).collect()
        let (weight_start, _) = self.push_cumulative_weights(weights)
        self.emit(
          Turns(start~, weight_start~, count=ids.length(), lap=lap.count),
        )
      }
    }
    Reverse(child) => {
      let id = compile_child(child)
      if self.is_silence(id) {
        self.silence_id
      } else {
        self.emit(Reverse(child=id))
      }
    }
    Fast(child, scale) =>
      self.emit_affine(
        compile_child(child),
        scale.factor,
        @time.Rational::zero(),
      )
    Slow(child, scale) =>
      self.emit_affine(
        compile_child(child),
        scale.factor.reciprocal(),
        @time.Rational::zero(),
      )
    Shift(child, delta) =>
      self.emit_affine(compile_child(child), @time.Rational::one(), delta)
    Iter(child, cycles) => {
      let id = compile_child(child)
      if self.is_silence(id) || cycles.count == 1 {
        id
      } else {
        self.emit(Iter(child=id, cycles=cycles.count.to_int64()))
      }
    }
    LoopCycle(child, loop_span) => {
      let id = compile_child(child)
      if self.is_silence(id) {
        self.silence_id
      } else {
        self.emit(
          LoopCycle(
            child=id,
            start=loop_span.start.to_int64(),
            cycles=loop_span.cycles.count.to_int64(),
          ),
        )
      }
    }
    Scramble(child, scramble) => {
      let id = compile_child(child)
      if self.is_silence(id) || scramble.is_identity() {
        id
      } else {
        self.emit(
          Scramble(
            child=id,
            slots=scramble.slots.to_int64(),
            threshold=scramble.probability.u53_threshold(),
            seed=scramble.seed,
          ),
        )
      }
    }
    Ply(child, count) => {
      let id = compile_child(child)
      let repeats = count.value
      if self.is_silence(id) || repeats == 1 {
        id
      } else {
        self.emit(Ply(child=id, count=repeats))
      }
    }
    Euclid(child, rhythm) => {
      let id = compile_child(child)
      if self.is_silence(id) || rhythm.is_silent() {
        self.silence_id
      } else {
        self.emit(Euclid(child=id, rhythm~))
      }
    }
    Degrade(child, probability, step) => {
      let id = compile_child(child)
      if self.is_silence(id) || probability.value >= 1.0 {
        self.silence_id
      } else if probability.value <= 0.0 {
        id
      } else {
        let rng_seed = degrade_rng_seed(seed_child(child), step)
        self.emit(
          Degrade(
            child=id,
            seed=rng_seed,
            threshold=probability.u53_threshold(),
          ),
        )
      }
    }
    Every(left, right, cycles) => {
      let base = compile_child(left)
      let alternate = compile_child(right)
      if self.is_silence(base) && self.is_silence(alternate) {
        self.silence_id
      } else {
        self.emit(Every(base~, alternate~, cycles=cycles.count.to_int64()))
      }
    }
  }
}

///|
fn[L] ScoreCompiler::compile_tree(
  self : ScoreCompiler,
  tree : PatternTree[L],
  compile_leaf : (L) -> InstructionId raise VmCompileError,
  seed_leaf : (L) -> @identity.ContentSeed,
) -> InstructionId raise VmCompileError {
  match tree {
    Leaf(value) => compile_leaf(value)
    Combine(structure) =>
      self.compile_structure(
        structure,
        child => self.compile_tree(child, compile_leaf, seed_leaf),
        child => child.fold(combine=seed_structure, leaf=seed_leaf),
      )
  }
}

///|
fn ScoreCompiler::compile_voice_tree(
  self : ScoreCompiler,
  tree : PatternTree[@palette.Sound],
) -> InstructionId raise VmCompileError {
  self.compile_tree(
    tree,
    sound => self.emit(Voice(sound=self.intern_sound(sound))),
    seed_voice_leaf,
  )
}

///|
fn ScoreCompiler::compile_slice_tree(
  self : ScoreCompiler,
  tree : PatternTree[Int32],
  slice_count : Int32,
) -> InstructionId raise VmCompileError {
  self.compile_tree(
    tree,
    index => {
      let begin = index.to_double() / slice_count.to_double()
      let end = if index + 1 == slice_count {
        1.0
      } else {
        (index + 1).to_double() / slice_count.to_double()
      }
      self.emit(SliceTrigger(begin~, end~))
    },
    index => seed_slice_leaf(slice_count, index),
  )
}

///|
fn ScoreCompiler::compile_struct_tree(
  self : ScoreCompiler,
  tree : PatternTree[Unit],
) -> InstructionId raise VmCompileError {
  self.compile_tree(tree, _ => self.emit(Pulse), seed_struct_leaf)
}

///|
fn ScoreCompiler::compile_control_tree(
  self : ScoreCompiler,
  tree : PatternTree[ControlInput],
  control : ScoreControl,
) -> InstructionId raise VmCompileError {
  let keys = control.keys()
  let mut mask = ControlMask::empty()
  for key in keys {
    mask = mask.insert(self.intern_control(key))
  }
  self.compile_tree(
    tree,
    input => {
      match input {
        Value(val) => self.emit(ControlValue(slots=mask, value=val))
        Signal(shape, low~, high~, rate~) => {
          let bus = BusId(self.buses.length())
          self.buses.push({ shape, low, high, rate, })
          self.emit(ControlSignal(slots=mask, bus~))
        }
      }
    },
    input => seed_control_input(control, input),
  )
}

///|
fn ScoreCompiler::compile_expr(
  self : ScoreCompiler,
  expr : PatternExpr,
) -> InstructionId raise VmCompileError {
  match self.expr_memo.get(expr) {
    Some(cached) => return cached
    None => ()
  }
  let atom = self.intern_atom(self.anchors.bind(a => a.atom_for(expr)))
  let compiled = match expr.kind {
    Combine(structure) =>
      self.compile_structure(structure, child => self.compile_expr(child), child => {
        child.content_seed(self.seed_memo)
      })
    Play(note) => {
      let sound = self.intern_sound(note.sound)
      self.emit(Play(sound~, pitch=note.pitch, atom~))
    }
    Chord(chord_sound, notes) => {
      let sound = self.intern_sound(chord_sound)
      if notes.is_empty() {
        self.silence_id
      } else {
        let ids : Array[InstructionId] = []
        for midi in notes {
          ids.push(self.emit(Play(sound~, pitch=midi.to_double(), atom~)))
        }
        self.emit_stack(ids)
      }
    }
    Reference(node_id, child, label~) => {
      let inner = self.compile_expr(child)
      if self.is_silence(inner) {
        self.silence_id
      } else {
        let binding = self.anchors.bind(a => a.binding_for(expr))
        let anchor = AnchorId(self.references.length())
        self.references.push({ node_id, label, binding, })
        self.emit(Reference(child=inner, anchor~))
      }
    }
    Jux(base, changed) => {
      let left = self.compile_expr(base)
      let right = self.compile_expr(changed)
      if self.is_silence(left) && self.is_silence(right) {
        self.silence_id
      } else {
        let pan_slot = self.intern_control(Pan)
        let left_pan = if self.is_silence(left) {
          self.silence_id
        } else {
          self.emit(
            SetControl(
              child=left,
              slots=ControlMask::single(pan_slot),
              value=-1.0,
            ),
          )
        }
        let right_pan = if self.is_silence(right) {
          self.silence_id
        } else {
          self.emit(
            SetControl(
              child=right,
              slots=ControlMask::single(pan_slot),
              value=1.0,
            ),
          )
        }
        self.emit_stack([left_pan, right_pan])
      }
    }
    Instruments(base, voices) => {
      let left = self.compile_expr(base)
      let right = self.compile_voice_tree(voices)
      if self.is_silence(left) {
        self.silence_id
      } else {
        self.emit(Instruments(child=left, voices=right))
      }
    }
    Retrigger(base, Slice(indices, slice_count)) => {
      let left = self.compile_expr(base)
      let right = self.compile_slice_tree(indices, slice_count)
      if self.is_silence(left) || self.is_silence(right) {
        self.silence_id
      } else {
        let begin_slot = self.intern_control(Begin)
        let end_slot = self.intern_control(End)
        self.emit(Retrigger(body=left, triggers=right, begin_slot~, end_slot~))
      }
    }
    Retrigger(base, Struct(rhythm)) => {
      let left = self.compile_expr(base)
      let right = self.compile_struct_tree(rhythm)
      if self.is_silence(left) || self.is_silence(right) {
        self.silence_id
      } else {
        self.emit(
          Retrigger(
            body=left,
            triggers=right,
            begin_slot=ControlSlot::none(),
            end_slot=ControlSlot::none(),
          ),
        )
      }
    }
    Control(base, control, values) => {
      let left = self.compile_expr(base)
      if self.is_silence(left) {
        self.silence_id
      } else {
        let keys = control.keys()
        if keys.is_empty() {
          left
        } else {
          fn intern_keys() -> ControlMask raise VmCompileError {
            let mut slots = ControlMask::empty()
            for key in keys {
              slots = slots.insert(self.intern_control(key))
            }
            slots
          }
          match values {
            Leaf(Value(val)) =>
              self.emit(SetControl(child=left, slots=intern_keys(), value=val))
            Leaf(Signal(shape, low~, high~, rate~)) => {
              let slots = intern_keys()
              let bus = BusId(self.buses.length())
              self.buses.push({ shape, low, high, rate, })
              self.emit(FollowSignal(child=left, slots~, bus~))
            }
            Combine(_) => {
              let right = self.compile_control_tree(values, control)
              let bound_mask = if control_tree_has_keys(values) {
                intern_keys()
              } else {
                ControlMask::empty()
              }
              self.emit(ModulateControl(child=left, control=right, bound_mask~))
            }
          }
        }
      }
    }
  }
  self.expr_memo[expr] = compiled
  compiled
}

///|
fn rate_ceil(factor : @time.Rational) -> Int64 {
  if factor.numerator > factor.denominator {
    (factor.numerator + factor.denominator - 1L) / factor.denominator
  } else {
    1L
  }
}

///|
#valtype
priv struct NodeBudget {
  degrades : Int32
  voices : Int32
  controls : Int32
  references : Int32
  clocks : Int32
  stack : Int32
}

///|
/// A node with nothing below it.
fn NodeBudget::leaf() -> NodeBudget {
  { degrades: 0, voices: 0, controls: 0, references: 0, clocks: 0, stack: 1, }
}

///|
/// Those of a node that changes the clock of its child.
fn NodeBudget::on_own_clock(self : NodeBudget) -> NodeBudget {
  { ..self, clocks: 1 + self.clocks, }
}

///|
/// Room for either of two nodes: the larger need of each kind.
fn NodeBudget::widest(self : NodeBudget, other : NodeBudget) -> NodeBudget {
  {
    degrades: self.degrades.max(other.degrades),
    voices: self.voices.max(other.voices),
    controls: self.controls.max(other.controls),
    references: self.references.max(other.references),
    clocks: self.clocks.max(other.clocks),
    stack: self.stack.max(other.stack),
  }
}

///|
/// Bottom-up O(V + E) memoized budget verification and worst-case per-cycle
/// event cost analysis over the compiled DAG.
fn ScoreCompiler::verify_and_cost(
  self : ScoreCompiler,
  roots : Array[(InstructionId, @time.Rational)],
) -> Int64 raise VmCompileError {
  let instructions = self.instructions
  let children = self.children
  let node_count = instructions.length()
  let budget_memo : Array[NodeBudget?] = Array::make(node_count, None)
  let fanout_memo = Array::make(node_count, -1L)
  let cost_memo = Array::make(node_count, -1L)

  letrec verify = fn(node : InstructionId) -> NodeBudget raise VmCompileError {
    match budget_memo[node.0] {
      Some(cached) => return cached
      None => ()
    }
    let budget : NodeBudget = match instructions[node.0] {
      Silence
      | Voice(..)
      | Play(..)
      | ControlValue(..)
      | ControlSignal(..)
      | SliceTrigger(..)
      | Pulse => NodeBudget::leaf()
      Stack(start~, count~) => widest_child(start, count, count - 1)
      // A sequence also keeps a frame to continue over more than one cycle.
      Sequence(start~, count~) | Weighted(start~, count~, ..) =>
        widest_child(start, count, count).on_own_clock()
      Turns(start~, count~, ..) => {
        let child_budget = widest_child(start, count, 0).on_own_clock()
        { ..child_budget, stack: 1 + child_budget.stack, }
      }
      Affine(child~, ..) => verify(child).on_own_clock()
      Ply(child~, ..) => verify(child)
      Reverse(child~) | Iter(child~, ..) | LoopCycle(child~, ..) => {
        let child_budget = verify(child).on_own_clock()
        { ..child_budget, stack: 1 + child_budget.stack, }
      }
      Scramble(child~, slots~, ..) => {
        let child_budget = verify(child).on_own_clock()
        { ..child_budget, stack: slots.to_int() + child_budget.stack, }
      }
      Euclid(child~, rhythm~) => {
        let child_budget = verify(child).on_own_clock()
        let pulses = rhythm.pulses()
        let extra_siblings = if pulses > 1 { pulses - 1 } else { 0 }
        { ..child_budget, stack: 1 + extra_siblings + child_budget.stack, }
      }
      Every(base~, alternate~, ..) => {
        let either = verify(base).widest(verify(alternate)).on_own_clock()
        { ..either, stack: 1 + either.stack, }
      }
      Degrade(child~, ..) => {
        let child_budget = verify(child)
        { ..child_budget, degrades: child_budget.degrades + 1, }
      }
      Reference(child~, ..) => {
        let child_budget = verify(child)
        { ..child_budget, references: child_budget.references + 1, }
      }
      SetControl(child~, ..) | FollowSignal(child~, ..) => {
        let child_budget = verify(child)
        { ..child_budget, controls: child_budget.controls + 1, }
      }
      Instruments(child~, voices~) => {
        let child_budget = verify(child)
        let voice_budget = verify(voices)
        {
          ..child_budget,
          // A voice is asked for on a clock of its own, not on that of the note.
          voices: child_budget.voices + 1,
          stack: child_budget.stack + voice_budget.stack,
        }
      }
      ModulateControl(child~, control~, ..) => {
        let child_budget = verify(child)
        let control_budget = verify(control)
        {
          ..child_budget,
          controls: child_budget.controls + 1,
          clocks: child_budget.clocks.max(control_budget.clocks),
          stack: child_budget.stack + control_budget.stack,
        }
      }
      Retrigger(body~, triggers~, begin_slot~, ..) => {
        let trigger_budget = verify(triggers)
        let body_budget = verify(body)
        let slice_controls = if begin_slot.is_present() { 2 } else { 0 }
        {
          degrades: trigger_budget.degrades.max(body_budget.degrades),
          voices: trigger_budget.voices.max(body_budget.voices),
          controls: slice_controls +
          trigger_budget.controls +
          body_budget.controls,
          references: trigger_budget.references + body_budget.references,
          clocks: trigger_budget.clocks.max(body_budget.clocks),
          stack: trigger_budget.stack + body_budget.stack,
        }
      }
    }
    if budget.degrades > MAX_VM_DEGRADE_DEPTH {
      raise DegradeDepthExceeded(budget.degrades)
    }
    if budget.voices > MAX_VM_VOICE_DEPTH {
      raise VoiceDepthExceeded(budget.voices)
    }
    if budget.controls > MAX_VM_CONTROL_DEPTH {
      raise ControlDepthExceeded(budget.controls)
    }
    if budget.references > MAX_VM_REFERENCE_DEPTH {
      raise ReferenceDepthExceeded(budget.references)
    }
    if budget.stack > MAX_VM_FRAMES {
      raise StackDepthExceeded(budget.stack)
    }
    if budget.clocks > MAX_VM_CLOCK_DEPTH {
      raise ClockDepthExceeded(budget.clocks)
    }
    budget_memo[node.0] = Some(budget)
    budget
  }
  // The widest of `count` children from `start`. `waiting` frames lie on the
  // stack below the first child, and one fewer below each next while there are
  // any: the siblings still to run.
  and widest_child = fn(
    start : Int32,
    count : Int32,
    waiting : Int32,
  ) -> NodeBudget raise VmCompileError {
    let mut budget = NodeBudget::leaf()
    for index in 0..<count {
      let child = verify(children[start + index])
      budget = budget.widest({
        ..child,
        stack: (waiting - index).max(0) + child.stack,
      })
    }
    budget
  }

  letrec point_fanout = fn(node : InstructionId) -> Int64 {
    let cached = fanout_memo[node.0]
    if cached >= 0L {
      return cached
    }
    let fanout = match instructions[node.0] {
      Silence => 0L
      Voice(..)
      | Play(..)
      | ControlValue(..)
      | ControlSignal(..)
      | SliceTrigger(..)
      | Pulse => 1L
      Stack(start~, count~) => {
        let mut total = 0L
        for index in 0..<count {
          total += point_fanout(children[start + index])
        }
        total
      }
      Sequence(start~, count~)
      | Weighted(start~, count~, ..)
      | Turns(start~, count~, ..) => {
        let mut widest = 0L
        for index in 0..<count {
          let child_fanout = point_fanout(children[start + index])
          if child_fanout > widest {
            widest = child_fanout
          }
        }
        widest
      }
      Every(base~, alternate~, ..) => {
        let base_fanout = point_fanout(base)
        let alt_fanout = point_fanout(alternate)
        if base_fanout > alt_fanout {
          base_fanout
        } else {
          alt_fanout
        }
      }
      Retrigger(body~, triggers~, ..) =>
        point_fanout(body) * point_fanout(triggers)
      Affine(child~, ..)
      | Reverse(child~)
      | Iter(child~, ..)
      | LoopCycle(child~, ..)
      | Scramble(child~, ..)
      | Ply(child~, ..)
      | Euclid(child~, ..)
      | Degrade(child~, ..)
      | Instruments(child~, ..)
      | Reference(child~, ..)
      | SetControl(child~, ..)
      | FollowSignal(child~, ..)
      | ModulateControl(child~, ..) => point_fanout(child)
    }
    fanout_memo[node.0] = fanout
    fanout
  }
  and static_cost = fn(node : InstructionId) -> Int64 {
    let cached = cost_memo[node.0]
    if cached >= 0L {
      return cached
    }
    let cost = match instructions[node.0] {
      Silence | Voice(..) | ControlValue(..) | ControlSignal(..) => 0L
      Play(..) | SliceTrigger(..) | Pulse => 1L
      Stack(start~, count~)
      | Sequence(start~, count~)
      | Weighted(start~, count~, ..) => {
        let mut total = 0L
        for index in 0..<count {
          total += static_cost(children[start + index])
        }
        total
      }
      Turns(start~, count~, ..) => {
        let mut most = 0L
        for index in 0..<count {
          most = most.max(static_cost(children[start + index]))
        }
        most
      }
      Affine(child~, factor~, ..) => static_cost(child) * rate_ceil(factor)
      Scramble(child~, slots~, ..) => static_cost(child) * slots
      Reverse(child~)
      | Iter(child~, ..)
      | LoopCycle(child~, ..)
      | Degrade(child~, ..)
      | Reference(child~, ..)
      | SetControl(child~, ..)
      | FollowSignal(child~, ..)
      | ModulateControl(child~, ..)
      | Instruments(child~, ..) => static_cost(child)
      Ply(child~, count~) => static_cost(child) * count.to_int64()
      Every(base~, alternate~, ..) => {
        let base_cost = static_cost(base)
        let alt_cost = static_cost(alternate)
        if base_cost > alt_cost {
          base_cost
        } else {
          alt_cost
        }
      }
      Euclid(child~, rhythm~) => static_cost(child) * rhythm.pulses().to_int64()
      Retrigger(body~, triggers~, ..) => {
        let fanout = point_fanout(body)
        let multiplier = if fanout > 1L { fanout } else { 1L }
        static_cost(triggers) * multiplier
      }
    }
    cost_memo[node.0] = cost
    cost
  }

  let mut peak_cost = 0L
  for item in roots {
    let (root, rate) = item
    ignore(verify(root))
    let section_cost = static_cost(root) * rate_ceil(rate)
    if section_cost > peak_cost {
      peak_cost = section_cost
    }
  }
  peak_cost
}

///|
fn ScoreCompiler::finish(
  self : ScoreCompiler,
  static_cost_per_cycle : Int64,
  mode : ProgramMode,
) -> ScoreProgram {
  {
    instructions: ReadOnlyArray::from_array(self.instructions),
    children: ReadOnlyArray::from_array(self.children),
    cumulative_weights: ReadOnlyArray::from_array(self.cumulative_weights),
    sounds: ReadOnlyArray::from_array(self.sounds),
    control_keys: ReadOnlyArray::from_array(self.control_keys),
    buses: ReadOnlyArray::from_array(self.buses),
    atoms: ReadOnlyArray::from_array(self.atoms),
    references: ReadOnlyArray::from_array(self.references),
    instruction_count: self.instructions.length(),
    static_cost_per_cycle,
    mode,
  }
}

///|
/// Compile a `Pattern` into a flat, statically verified `ScoreProgram` for `ScoreVM`.
pub fn ScoreProgram::compile(
  pattern : Pattern,
) -> ScoreProgram raise VmCompileError {
  ScoreProgram::compile_expr(pattern.expr())
}

///|
/// Compile this pattern into a `ScoreProgram` for `ScoreVM`.
pub fn Pattern::compile(self : Pattern) -> ScoreProgram raise VmCompileError {
  ScoreProgram::compile_expr(self.expr())
}

///|
/// Compile a `PatternExpr` into a flat, statically verified `ScoreProgram`.
#internal(score_compilation)
pub fn ScoreProgram::compile_expr(
  expr : PatternExpr,
  anchors? : SourceAnchors,
) -> ScoreProgram raise VmCompileError {
  let compiler = ScoreCompiler(anchors)
  let root = compiler.compile_expr(expr)
  let cost = compiler.verify_and_cost([(root, @time.Rational::one())])
  compiler.finish(cost, Loop(root))
}

///|
/// Compile a multi-section song arrangement into a single flat `ScoreProgram`.
pub fn ScoreProgram::compile_song(
  sections : ArrayView[SongSection],
  duration~ : @time.Rational,
  repeat~ : Bool = false,
) -> ScoreProgram raise VmCompileError {
  ScoreProgram::compile_song_anchored(sections, duration~, repeat~)
}

///|
/// Compile a multi-section song arrangement with source anchors for editor/live diagnostics.
#internal(score_compilation)
pub fn ScoreProgram::compile_song_anchored(
  sections : ArrayView[SongSection],
  duration~ : @time.Rational,
  repeat~ : Bool = false,
  anchors? : SourceAnchors,
) -> ScoreProgram raise VmCompileError {
  let compiler = ScoreCompiler(anchors)
  let compiled_sections : Array[CompiledSection] = []
  let roots : Array[(InstructionId, @time.Rational)] = []
  for section in sections {
    let root = compiler.compile_expr(section.root)
    let rate = section.rate.factor
    compiled_sections.push({
      start: section.start,
      end: section.end,
      rate,
      root,
    })
    roots.push((root, rate))
  }
  let peak_cost = compiler.verify_and_cost(roots)
  compiler.finish(
    peak_cost,
    Song(ReadOnlyArray::from_array(compiled_sections), duration, repeat),
  )
}

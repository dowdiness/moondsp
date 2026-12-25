///|
priv struct ScoreCompiler {
  instructions : Array[Instruction]
  children : Array[InstructionId]
  cumulative_weights : Array[Int32]
  sounds : Array[@sound.Sound]
  control_keys : Array[@control.Control]
  control_index : Map[@control.Control, ControlSlot]
  buses : Array[SignalBus]
  atoms : Array[@identity.SourceAtomId]
  references : Array[ReferenceAnchor]
  expr_memo : Map[PatternExpr, CompiledNode]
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
  sound : @sound.Sound,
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
/// Emit a `Scale` instruction, absorbing `Silence`, eliding identity scales,
/// and fusing adjacent `Scale` layers into a single instruction with a
/// precomputed reciprocal.
fn ScoreCompiler::emit_scale(
  self : ScoreCompiler,
  child : InstructionId,
  factor : @time.Rational,
) -> InstructionId {
  if self.is_silence(child) || factor == @time.Rational::one() {
    return child
  }
  if self.instructions[child.0] is Scale(child=inner, factor=inner_factor, ..) {
    let combined : @time.Rational? = Some(factor.mul_checked(inner_factor)) catch {
      _ => None
    }
    if combined is Some(merged) {
      if merged == @time.Rational::one() {
        return inner
      }
      return self.emit(
        Scale(child=inner, factor=merged, inverse=merged.reciprocal()),
      )
    }
  }
  self.emit(Scale(child~, factor~, inverse=factor.reciprocal()))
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
#valtype
priv struct CompiledNode {
  instruction : InstructionId
  seed : @identity.ContentSeed
}

///|
fn ScoreCompiler::compile_structure(
  self : ScoreCompiler,
  structure : PatternStructure[CompiledNode],
) -> CompiledNode {
  let seed = seed_structure(structure.map(node => node.seed))
  let instruction = match structure {
    Silence => self.silence_id
    Sequence(items) => {
      let count = items.length()
      if count == 0 {
        self.silence_id
      } else {
        let ids : Array[InstructionId] = []
        let mut all_silent = true
        for item in items {
          if !self.is_silence(item.instruction) {
            all_silent = false
          }
          ids.push(item.instruction)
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
        ids.push(item.instruction)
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
          let id = members[index].instruction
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
    Reverse(child) =>
      if self.is_silence(child.instruction) {
        self.silence_id
      } else {
        self.emit(Reverse(child=child.instruction))
      }
    Fast(child, scale) => self.emit_scale(child.instruction, scale.factor())
    Slow(child, scale) =>
      self.emit_scale(child.instruction, scale.factor().reciprocal())
    Iter(child, cycles) =>
      if self.is_silence(child.instruction) || cycles.count == 1 {
        child.instruction
      } else {
        self.emit(Iter(child=child.instruction, cycles=cycles.count.to_int64()))
      }
    LoopCycle(child, loop_span) =>
      if self.is_silence(child.instruction) {
        self.silence_id
      } else {
        self.emit(
          LoopCycle(
            child=child.instruction,
            start=loop_span.start.to_int64(),
            cycles=loop_span.cycles.count.to_int64(),
          ),
        )
      }
    Scramble(child, scramble) =>
      if self.is_silence(child.instruction) || scramble.is_identity() {
        child.instruction
      } else {
        self.emit(
          Scramble(
            child=child.instruction,
            slots=scramble.slots.to_int64(),
            threshold=scramble.probability.u53_threshold(),
            seed=scramble.seed,
          ),
        )
      }
    Ply(child, count) => {
      let repeats = count.value()
      if self.is_silence(child.instruction) || repeats == 1 {
        child.instruction
      } else {
        self.emit(Ply(child=child.instruction, count=repeats))
      }
    }
    Euclid(child, rhythm) =>
      if self.is_silence(child.instruction) || rhythm.is_silent() {
        self.silence_id
      } else {
        self.emit(Euclid(child=child.instruction, rhythm~))
      }
    Degrade(child, probability, step) => {
      let rng_seed = degrade_rng_seed(child.seed, step)
      if self.is_silence(child.instruction) || probability.value() >= 1.0 {
        self.silence_id
      } else if probability.value() <= 0.0 {
        child.instruction
      } else {
        self.emit(
          Degrade(
            child=child.instruction,
            seed=rng_seed,
            threshold=probability.u53_threshold(),
          ),
        )
      }
    }
    Every(left, right, cycles) =>
      if self.is_silence(left.instruction) && self.is_silence(right.instruction) {
        self.silence_id
      } else {
        self.emit(
          Every(
            base=left.instruction,
            alternate=right.instruction,
            cycles=cycles.count.to_int64(),
          ),
        )
      }
  }
  { instruction, seed, }
}

///|
fn ScoreCompiler::compile_voice_tree(
  self : ScoreCompiler,
  tree : PatternTree[@sound.Sound],
) -> CompiledNode {
  tree.fold(combine=structure => self.compile_structure(structure), leaf=sound => {
    let sound_id = self.intern_sound(sound)
    {
      instruction: self.emit(Voice(sound=sound_id)),
      seed: seed_voice_leaf(sound),
    }
  })
}

///|
fn ScoreCompiler::compile_slice_tree(
  self : ScoreCompiler,
  tree : PatternTree[Int32],
  slice_count : Int32,
) -> CompiledNode {
  tree.fold(combine=structure => self.compile_structure(structure), leaf=index => {
    let begin = index.to_double() / slice_count.to_double()
    let end = if index + 1 == slice_count {
      1.0
    } else {
      (index + 1).to_double() / slice_count.to_double()
    }
    {
      instruction: self.emit(SliceIndex(begin~, end~)),
      seed: seed_slice_leaf(slice_count, index),
    }
  })
}

///|
fn ScoreCompiler::compile_control_tree(
  self : ScoreCompiler,
  tree : PatternTree[ControlInput],
  control : ScoreControl,
  signal_source : @identity.SourceAtomId?,
) -> CompiledNode raise VmCompileError {
  let keys = control.keys()
  let slots : Array[(ControlSlot, @control.Control)] = []
  for key in keys {
    slots.push((self.intern_control(key), key))
  }
  tree.fold(combine=structure => self.compile_structure(structure), leaf=input => {
    match input {
      Value(val) => {
        let leaf_ops : Array[InstructionId] = []
        for item in slots {
          let (slot, _) = item
          leaf_ops.push(self.emit(ControlValue(slot~, value=val)))
        }
        let instruction = self.emit_stack(leaf_ops)
        { instruction, seed: seed_control_value(control, val), }
      }
      Signal(shape, low~, high~, rate~) => {
        let leaf_ops : Array[InstructionId] = []
        for item in slots {
          let (slot, key) = item
          let bus = BusId(self.buses.length())
          self.buses.push({
            shape,
            low,
            high,
            rate,
            control: key,
            source: signal_source,
          })
          leaf_ops.push(self.emit(ControlSignal(slot~, bus~)))
        }
        let instruction = self.emit_stack(leaf_ops)
        {
          instruction,
          seed: seed_signal_leaf(control, shape, low, high, rate),
        }
      }
    }
  })
}

///|
fn ScoreCompiler::compile_expr(
  self : ScoreCompiler,
  expr : PatternExpr,
) -> CompiledNode raise VmCompileError {
  match self.expr_memo.get(expr) {
    Some(cached) => return cached
    None => ()
  }
  let atom = self.intern_atom(self.anchors.bind(a => a.atom_for(expr)))
  let compiled : CompiledNode = match expr.kind {
    Combine(structure) =>
      self.compile_structure(structure.map(child => self.compile_expr(child)))
    Play(note) => {
      let sound = self.intern_sound(note.sound)
      {
        instruction: self.emit(Play(sound~, pitch=note.pitch, atom~)),
        seed: seed_note(note),
      }
    }
    Chord(chord_sound, notes) => {
      let sound = self.intern_sound(chord_sound)
      let seed = seed_chord(notes)
      if notes.is_empty() {
        { instruction: self.silence_id, seed, }
      } else {
        let ids : Array[InstructionId] = []
        for midi in notes {
          ids.push(self.emit(Play(sound~, pitch=midi.to_double(), atom~)))
        }
        { instruction: self.emit_stack(ids), seed, }
      }
    }
    Reference(node_id, child, label~) => {
      let inner = self.compile_expr(child)
      if self.is_silence(inner.instruction) {
        inner
      } else {
        let binding = self.anchors.bind(a => a.binding_for(expr))
        let anchor = AnchorId(self.references.length())
        self.references.push({ node_id, label, binding, })
        {
          instruction: self.emit(Reference(child=inner.instruction, anchor~)),
          seed: inner.seed,
        }
      }
    }
    Jux(base, changed) => {
      let left = self.compile_expr(base)
      let right = self.compile_expr(changed)
      let seed = seed_jux(left.seed, right.seed)
      if self.is_silence(left.instruction) && self.is_silence(right.instruction) {
        { instruction: self.silence_id, seed, }
      } else {
        let pan_slot = self.intern_control(Pan)
        let left_pan = if self.is_silence(left.instruction) {
          self.silence_id
        } else {
          self.emit(
            SetControl(child=left.instruction, slot=pan_slot, value=-1.0),
          )
        }
        let right_pan = if self.is_silence(right.instruction) {
          self.silence_id
        } else {
          self.emit(
            SetControl(child=right.instruction, slot=pan_slot, value=1.0),
          )
        }
        { instruction: self.emit_stack([left_pan, right_pan]), seed, }
      }
    }
    Instruments(base, voices) => {
      let left = self.compile_expr(base)
      let right = self.compile_voice_tree(voices)
      let seed = seed_instruments(left.seed, right.seed)
      let instruction = if self.is_silence(left.instruction) {
        self.silence_id
      } else {
        self.emit(Instruments(child=left.instruction, voices=right.instruction))
      }
      { instruction, seed, }
    }
    Slice(base, indices, slice_count) => {
      let left = self.compile_expr(base)
      let right = self.compile_slice_tree(indices, slice_count)
      let seed = seed_slice(left.seed, right.seed, slice_count)
      if self.is_silence(left.instruction) || self.is_silence(right.instruction) {
        { instruction: self.silence_id, seed, }
      } else {
        let begin_slot = self.intern_control(Begin)
        let end_slot = self.intern_control(End)
        {
          instruction: self.emit(
            Slice(
              body=left.instruction,
              indices=right.instruction,
              begin_slot~,
              end_slot~,
            ),
          ),
          seed,
        }
      }
    }
    SetControl(child, control, value) => {
      let inner = self.compile_expr(child)
      let seed = seed_set_control(inner.seed, control, value)
      if self.is_silence(inner.instruction) {
        { instruction: self.silence_id, seed, }
      } else {
        let mut instruction = inner.instruction
        for key in control.keys() {
          let slot = self.intern_control(key)
          instruction = self.emit(SetControl(child=instruction, slot~, value~))
        }
        { instruction, seed, }
      }
    }
    ModulateControl(base, values, control) => {
      let left = self.compile_expr(base)
      let signal_source = self.anchors.bind(a => a.signal_for(expr))
      match values {
        Leaf(Value(val)) => {
          let mut instruction = left.instruction
          for key in control.keys() {
            let slot = self.intern_control(key)
            instruction = self.emit(
              SetControl(child=instruction, slot~, value=val),
            )
          }
          let right_seed = seed_control_value(control, val)
          {
            instruction,
            seed: seed_modulate_control(left.seed, right_seed, control),
          }
        }
        Leaf(Signal(shape, low~, high~, rate~)) => {
          let mut instruction = left.instruction
          for key in control.keys() {
            let slot = self.intern_control(key)
            let bus = BusId(self.buses.length())
            self.buses.push({
              shape,
              low,
              high,
              rate,
              control: key,
              source: signal_source,
            })
            instruction = self.emit(
              FollowSignal(child=instruction, slot~, bus~),
            )
          }
          let right_seed = seed_signal_leaf(control, shape, low, high, rate)
          {
            instruction,
            seed: seed_modulate_control(left.seed, right_seed, control),
          }
        }
        Combine(_) => {
          let right = self.compile_control_tree(values, control, signal_source)
          {
            instruction: self.emit(
              ModulateControl(child=left.instruction, control=right.instruction),
            ),
            seed: seed_modulate_control(left.seed, right.seed, control),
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
fn max_i32(left : Int32, right : Int32) -> Int32 {
  if left > right {
    left
  } else {
    right
  }
}

///|
#valtype
priv struct NodeBudget {
  degrades : Int32
  voices : Int32
  controls : Int32
  references : Int32
  stack : Int32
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
      | SliceIndex(..) =>
        { degrades: 0, voices: 0, controls: 0, references: 0, stack: 1, }
      Stack(start~, count~) => {
        let mut degrades = 0
        let mut voices = 0
        let mut controls = 0
        let mut references = 0
        let mut peak_stack = 1
        for index in 0..<count {
          let child_budget = verify(children[start + index])
          degrades = max_i32(degrades, child_budget.degrades)
          voices = max_i32(voices, child_budget.voices)
          controls = max_i32(controls, child_budget.controls)
          references = max_i32(references, child_budget.references)
          peak_stack = max_i32(
            peak_stack,
            count - 1 - index + child_budget.stack,
          )
        }
        { degrades, voices, controls, references, stack: peak_stack, }
      }
      Sequence(start~, count~) | Weighted(start~, count~, ..) => {
        let mut degrades = 0
        let mut voices = 0
        let mut controls = 0
        let mut references = 0
        let mut peak_stack = 1
        for index in 0..<count {
          let child_budget = verify(children[start + index])
          degrades = max_i32(degrades, child_budget.degrades)
          voices = max_i32(voices, child_budget.voices)
          controls = max_i32(controls, child_budget.controls)
          references = max_i32(references, child_budget.references)
          // +1 for multi-cycle continuation frame, plus (count - 1 - index) siblings.
          peak_stack = max_i32(peak_stack, count - index + child_budget.stack)
        }
        { degrades, voices, controls, references, stack: peak_stack, }
      }
      Scale(child~, ..) | Ply(child~, ..) => verify(child)
      Reverse(child~) | Iter(child~, ..) | LoopCycle(child~, ..) => {
        let child_budget = verify(child)
        { ..child_budget, stack: 1 + child_budget.stack, }
      }
      Scramble(child~, slots~, ..) => {
        let child_budget = verify(child)
        { ..child_budget, stack: slots.to_int() + child_budget.stack, }
      }
      Euclid(child~, rhythm~) => {
        let child_budget = verify(child)
        let pulses = rhythm.pulses()
        let extra_siblings = if pulses > 1 { pulses - 1 } else { 0 }
        { ..child_budget, stack: 1 + extra_siblings + child_budget.stack, }
      }
      Every(base~, alternate~, ..) => {
        let base_budget = verify(base)
        let alt_budget = verify(alternate)
        {
          degrades: max_i32(base_budget.degrades, alt_budget.degrades),
          voices: max_i32(base_budget.voices, alt_budget.voices),
          controls: max_i32(base_budget.controls, alt_budget.controls),
          references: max_i32(base_budget.references, alt_budget.references),
          stack: 1 + max_i32(base_budget.stack, alt_budget.stack),
        }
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
          voices: child_budget.voices + 1,
          stack: child_budget.stack + voice_budget.stack,
        }
      }
      ModulateControl(child~, control~) => {
        let child_budget = verify(child)
        let control_budget = verify(control)
        {
          ..child_budget,
          controls: child_budget.controls + 1,
          stack: child_budget.stack + control_budget.stack,
        }
      }
      Slice(body~, indices~, ..) => {
        let index_budget = verify(indices)
        let body_budget = verify(body)
        {
          degrades: max_i32(index_budget.degrades, body_budget.degrades),
          voices: max_i32(index_budget.voices, body_budget.voices),
          controls: 2 + index_budget.controls + body_budget.controls,
          references: index_budget.references + body_budget.references,
          stack: index_budget.stack + body_budget.stack,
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
    budget_memo[node.0] = Some(budget)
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
      | SliceIndex(..) => 1L
      Stack(start~, count~) => {
        let mut total = 0L
        for index in 0..<count {
          total += point_fanout(children[start + index])
        }
        total
      }
      Sequence(start~, count~) | Weighted(start~, count~, ..) => {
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
      Slice(body~, indices~, ..) => point_fanout(body) * point_fanout(indices)
      Scale(child~, ..)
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
      Play(..) | SliceIndex(..) => 1L
      Stack(start~, count~)
      | Sequence(start~, count~)
      | Weighted(start~, count~, ..) => {
        let mut total = 0L
        for index in 0..<count {
          total += static_cost(children[start + index])
        }
        total
      }
      Scale(child~, factor~, ..) => static_cost(child) * rate_ceil(factor)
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
      Slice(body~, indices~, ..) => {
        let fanout = point_fanout(body)
        let multiplier = if fanout > 1L { fanout } else { 1L }
        static_cost(indices) * multiplier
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
  let cost = compiler.verify_and_cost([
    (root.instruction, @time.Rational::one()),
  ])
  compiler.finish(cost, Loop(root.instruction))
}

///|
/// Compile a multi-section song arrangement into a single flat `ScoreProgram`.
pub fn ScoreProgram::compile_song(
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
    let rate = section.rate.factor()
    compiled_sections.push({
      start: section.start,
      end: section.end,
      rate,
      root: root.instruction,
    })
    roots.push((root.instruction, rate))
  }
  let peak_cost = compiler.verify_and_cost(roots)
  compiler.finish(
    peak_cost,
    Song(ReadOnlyArray::from_array(compiled_sections), duration, repeat),
  )
}

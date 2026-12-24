///|
priv struct VmCompiler {
  ops : Array[VmOp]
  children : Array[Int32]
  weights : Array[Int32]
  sounds : Array[@sound.Sound]
  control_keys : Array[@control.Control]
  control_index : Map[@control.Control, Int32]
  buses : Array[VmBus]
  atoms : Array[@identity.SourceAtomId]
  refs : Array[VmRef]
  anchors : SourceAnchors?
}

///|
fn VmCompiler::VmCompiler(anchors : SourceAnchors?) -> VmCompiler {
  {
    ops: [],
    children: [],
    weights: [],
    sounds: [],
    control_keys: [],
    control_index: Map([]),
    buses: [],
    atoms: [],
    refs: [],
    anchors,
  }
}

///|
fn VmCompiler::emit(self : VmCompiler, op : VmOp) -> Int32 {
  let id = self.ops.length()
  self.ops.push(op)
  id
}

///|
fn VmCompiler::intern_sound(self : VmCompiler, sound : @sound.Sound) -> Int32 {
  for i in 0..<self.sounds.length() {
    if self.sounds[i] == sound {
      return i
    }
  }
  let id = self.sounds.length()
  self.sounds.push(sound)
  id
}

///|
fn VmCompiler::intern_control(
  self : VmCompiler,
  key : @control.Control,
) -> Int32 raise VmCompileError {
  match self.control_index.get(key) {
    Some(id) => id
    None => {
      let id = self.control_keys.length()
      if id >= MAX_VM_CONTROLS {
        raise ControlLimitExceeded(id + 1)
      }
      self.control_keys.push(key)
      self.control_index[key] = id
      id
    }
  }
}

///|
fn VmCompiler::intern_atom(
  self : VmCompiler,
  atom : @identity.SourceAtomId?,
) -> Int32 {
  match atom {
    None => -1
    Some(id) => {
      let idx = self.atoms.length()
      self.atoms.push(id)
      idx
    }
  }
}

///|
fn VmCompiler::push_children(
  self : VmCompiler,
  ids : Array[Int32],
  ws : Array[Int32],
) -> Int32 {
  let start = self.children.length()
  for i in 0..<ids.length() {
    self.children.push(ids[i])
    self.weights.push(ws[i])
  }
  start
}

///|
#valtype
priv struct CompiledNode {
  op : Int32
  seed : @identity.ContentSeed
}

///|
fn vm_compose_seed(
  kind : String,
  items : Array[CompiledNode],
  params~ : String = "",
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose(kind, items, item => item.seed, params~)
}

///|
fn VmCompiler::compile_structure(
  self : VmCompiler,
  structure : PatternStructure[CompiledNode],
) -> CompiledNode {
  match structure {
    Silence =>
      {
        op: self.emit(OpSilence),
        seed: @identity.ContentSeed::from_text("silence"),
      }
    Sequence(items) => {
      let len = items.length()
      if len == 0 {
        return {
          op: self.emit(OpSilence),
          seed: @identity.ContentSeed::from_text("silence"),
        }
      }
      if len == 1 {
        return items[0]
      }
      let ids : Array[Int32] = []
      let ws : Array[Int32] = []
      let nodes : Array[CompiledNode] = []
      for item in items {
        ids.push(item.op)
        ws.push(1)
        nodes.push(item)
      }
      let start = self.push_children(ids, ws)
      {
        op: self.emit(OpWeighted(start, len, len)),
        seed: vm_compose_seed("seq", nodes),
      }
    }
    Stack(items) => {
      let len = items.length()
      if len == 0 {
        return {
          op: self.emit(OpSilence),
          seed: @identity.ContentSeed::from_text("silence"),
        }
      }
      if len == 1 {
        return items[0]
      }
      let ids : Array[Int32] = []
      let ws : Array[Int32] = []
      let nodes : Array[CompiledNode] = []
      for item in items {
        ids.push(item.op)
        ws.push(1)
        nodes.push(item)
      }
      let start = self.push_children(ids, ws)
      {
        op: self.emit(OpStack(start, len)),
        seed: vm_compose_seed("stack", nodes),
      }
    }
    Weighted(slots) => {
      let members = slots.members()
      let slot_weights = slots.weights()
      let len = members.length()
      if len == 0 {
        return {
          op: self.emit(OpSilence),
          seed: @identity.ContentSeed::from_text("silence"),
        }
      }
      let ids : Array[Int32] = []
      let ws : Array[Int32] = []
      let mut total = 0
      for i in 0..<len {
        ids.push(members[i].op)
        ws.push(slot_weights[i])
        total += slot_weights[i]
      }
      let start = self.push_children(ids, ws)
      let params = slot_weights.map(w => w.to_string()).join(":")
      {
        op: self.emit(OpWeighted(start, len, total)),
        seed: vm_compose_seed("weighted_seq", members, params~),
      }
    }
    Reverse(child) =>
      { op: self.emit(OpRev(child.op)), seed: vm_compose_seed("rev", [child]), }
    Fast(child, scale) => {
      let factor = scale.factor()
      let params = "\{factor.numerator}:\{factor.denominator}"
      let op = if factor == @time.Rational::one() {
        child.op
      } else {
        self.emit(OpScale(child.op, factor))
      }
      { op, seed: vm_compose_seed("fast", [child], params~), }
    }
    Slow(child, scale) => {
      let factor = scale.factor()
      let params = "\{factor.numerator}:\{factor.denominator}"
      let op = if factor == @time.Rational::one() {
        child.op
      } else {
        self.emit(OpScale(child.op, factor.reciprocal()))
      }
      { op, seed: vm_compose_seed("slow", [child], params~), }
    }
    Iter(child, cycles) => {
      let n = cycles.count
      let op = if n == 1 {
        child.op
      } else {
        self.emit(OpIter(child.op, n.to_int64()))
      }
      { op, seed: vm_compose_seed("iter", [child], params="\{n}"), }
    }
    LoopCycle(child, loop_span) => {
      let params = "\{loop_span.start}:\{loop_span.cycles.count}"
      {
        op: self.emit(
          OpLoopCycle(
            child.op,
            loop_span.start.to_int64(),
            loop_span.cycles.count.to_int64(),
          ),
        ),
        seed: vm_compose_seed("loopCycle", [child], params~),
      }
    }
    Scramble(child, scramble) => {
      let params = "\{scramble.slots}:\{scramble.probability.value()}:\{scramble.seed}"
      let op = if scramble.is_identity() {
        child.op
      } else {
        self.emit(
          OpScramble(
            child.op,
            scramble.slots.to_int64(),
            scramble.probability.u53_threshold(),
            scramble.seed,
          ),
        )
      }
      { op, seed: vm_compose_seed("scramble", [child], params~), }
    }
    Ply(child, count) => {
      let n = count.value()
      let op = if n == 1 { child.op } else { self.emit(OpPly(child.op, n)) }
      { op, seed: vm_compose_seed("ply", [child], params="\{n}"), }
    }
    Euclid(child, rhythm) => {
      let params = "\{rhythm}"
      {
        op: self.emit(OpEuclid(child.op, rhythm)),
        seed: vm_compose_seed("euclid", [child], params~),
      }
    }
    Degrade(child, probability, step) => {
      let salt = degrade_salt(step)
      let params = "\{probability.value()}\{salt}"
      let rng_seed = child.seed
        .then(@identity.ContentSeed::from_text(salt))
        .rng_seed()
      let seed = vm_compose_seed("degrade", [child], params~)
      let op = if probability.value() <= 0.0 {
        child.op
      } else if probability.value() >= 1.0 {
        self.emit(OpSilence)
      } else {
        self.emit(OpDegrade(child.op, rng_seed, probability.u53_threshold()))
      }
      { op, seed, }
    }
    Every(left, right, cycles) => {
      let n = cycles.count
      let op = if n == 1 {
        right.op
      } else {
        self.emit(OpEvery(left.op, right.op, n.to_int64()))
      }
      { op, seed: vm_compose_seed("every", [left, right], params="\{n}"), }
    }
  }
}

///|
fn VmCompiler::compile_voice_tree(
  self : VmCompiler,
  tree : PatternTree[@sound.Sound],
) -> CompiledNode {
  tree.fold(combine=s => self.compile_structure(s), leaf=sound => {
    let sid = self.intern_sound(sound)
    {
      op: self.emit(OpVoice(sid)),
      seed: @identity.ContentSeed::from_text("voice:\{sound.name()}"),
    }
  })
}

///|
fn VmCompiler::compile_slice_tree(
  self : VmCompiler,
  tree : PatternTree[Int32],
  count : Int32,
) -> CompiledNode {
  tree.fold(combine=s => self.compile_structure(s), leaf=index => {
    let begin = index.to_double() / count.to_double()
    let end = if index + 1 == count {
      1.0
    } else {
      (index + 1).to_double() / count.to_double()
    }
    {
      op: self.emit(OpSliceIdx(begin, end)),
      seed: @identity.ContentSeed::from_text("slice:\{count}:\{index}"),
    }
  })
}

///|
fn VmCompiler::compile_control_tree(
  self : VmCompiler,
  tree : PatternTree[ControlInput],
  control : ScoreControl,
  signal_source : @identity.SourceAtomId?,
) -> CompiledNode raise VmCompileError {
  let keys = control.keys()
  let slots : Array[(Int32, @control.Control)] = []
  for key in keys {
    slots.push((self.intern_control(key), key))
  }
  let name = control.name()
  tree.fold(combine=s => self.compile_structure(s), leaf=input => {
    match input {
      Value(val) => {
        let leaf_ops : Array[Int32] = []
        let ws : Array[Int32] = []
        for item in slots {
          let (slot, _) = item
          leaf_ops.push(self.emit(OpCtrlVal(slot, val)))
          ws.push(1)
        }
        let op = match leaf_ops {
          [only] => only
          _ => {
            let start = self.push_children(leaf_ops, ws)
            self.emit(OpStack(start, leaf_ops.length()))
          }
        }
        {
          op,
          seed: @identity.ContentSeed::from_text("control:\{name}:\{val}"),
        }
      }
      Signal(shape, low~, high~, rate~) => {
        let signature = signal_signature(shape, low, high, rate)
        let leaf_ops : Array[Int32] = []
        let ws : Array[Int32] = []
        for item in slots {
          let (slot, key) = item
          let bus_id = self.buses.length()
          self.buses.push({
            shape,
            low,
            high,
            rate,
            control: key,
            source: signal_source,
          })
          leaf_ops.push(self.emit(OpCtrlBus(slot, bus_id)))
          ws.push(1)
        }
        let op = match leaf_ops {
          [only] => only
          _ => {
            let start = self.push_children(leaf_ops, ws)
            self.emit(OpStack(start, leaf_ops.length()))
          }
        }
        {
          op,
          seed: @identity.ContentSeed::from_text("signal:\{name}:\{signature}"),
        }
      }
    }
  })
}

///|
fn VmCompiler::compile_expr(
  self : VmCompiler,
  expr : PatternExpr,
) -> CompiledNode raise VmCompileError {
  let atom_idx = self.intern_atom(self.anchors.bind(a => a.atom_for(expr)))
  match expr.kind {
    Combine(structure) =>
      self.compile_structure(structure.map(child => self.compile_expr(child)))
    Play(note) => {
      let sid = self.intern_sound(note.sound)
      {
        op: self.emit(OpPlay(sid, note.pitch, atom_idx)),
        seed: @identity.ContentSeed::from_text(note.content()),
      }
    }
    Chord(sound, notes) => {
      let sid = self.intern_sound(sound)
      let seed = @identity.ContentSeed::from_text(
        "chord:\{notes.map(n => n.to_string()).join(":")}",
      )
      if notes.is_empty() {
        return { op: self.emit(OpSilence), seed, }
      }
      let ids : Array[Int32] = []
      let ws : Array[Int32] = []
      for midi in notes {
        ids.push(self.emit(OpPlay(sid, midi.to_double(), atom_idx)))
        ws.push(1)
      }
      let op = if ids.length() == 1 {
        ids[0]
      } else {
        let start = self.push_children(ids, ws)
        self.emit(OpStack(start, ids.length()))
      }
      { op, seed, }
    }
    Reference(node_id, child, label~) => {
      let compiled = self.compile_expr(child)
      let binding = self.anchors.bind(a => a.binding_for(expr))
      let ref_idx = self.refs.length()
      self.refs.push({ node_id, label, binding, })
      { op: self.emit(OpRef(compiled.op, ref_idx)), seed: compiled.seed, }
    }
    Jux(base, changed) => {
      let left = self.compile_expr(base)
      let right = self.compile_expr(changed)
      let pan_slot = self.intern_control(Pan)
      let left_pan = self.emit(OpSetCtrl(left.op, pan_slot, -1.0))
      let right_pan = self.emit(OpSetCtrl(right.op, pan_slot, 1.0))
      let start = self.push_children([left_pan, right_pan], [1, 1])
      {
        op: self.emit(OpStack(start, 2)),
        seed: vm_compose_seed("jux", [left, right]),
      }
    }
    Instruments(base, voices) => {
      let left = self.compile_expr(base)
      let right = self.compile_voice_tree(voices)
      {
        op: self.emit(OpInstruments(left.op, right.op)),
        seed: vm_compose_seed("instruments", [left, right]),
      }
    }
    Slice(base, indices, count) => {
      let left = self.compile_expr(base)
      let right = self.compile_slice_tree(indices, count)
      let begin_slot = self.intern_control(Begin)
      let end_slot = self.intern_control(End)
      {
        op: self.emit(OpSlice(left.op, right.op, begin_slot, end_slot)),
        seed: vm_compose_seed("slice", [left, right], params="\{count}"),
      }
    }
    SetControl(child, control, value) => {
      let compiled = self.compile_expr(child)
      let mut op = compiled.op
      for key in control.keys() {
        let slot = self.intern_control(key)
        op = self.emit(OpSetCtrl(op, slot, value))
      }
      let params = "\{control.name()}:\{value}"
      { op, seed: vm_compose_seed("merge_control", [compiled], params~), }
    }
    ModulateControl(base, values, control) => {
      let left = self.compile_expr(base)
      let signal_source = self.anchors.bind(a => a.signal_for(expr))
      match values {
        Leaf(Value(val)) => {
          let mut op = left.op
          for key in control.keys() {
            let slot = self.intern_control(key)
            op = self.emit(OpSetCtrl(op, slot, val))
          }
          let params = "\{control.name()}:\{val}"
          { op, seed: vm_compose_seed("merge_control", [left], params~), }
        }
        Leaf(Signal(shape, low~, high~, rate~)) => {
          let mut op = left.op
          for key in control.keys() {
            let slot = self.intern_control(key)
            let bus_id = self.buses.length()
            self.buses.push({
              shape,
              low,
              high,
              rate,
              control: key,
              source: signal_source,
            })
            op = self.emit(OpFollow(op, slot, bus_id))
          }
          let signature = signal_signature(shape, low, high, rate)
          let right_seed = @identity.ContentSeed::from_text(
            "signal:\{control.name()}:\{signature}",
          )
          {
            op,
            seed: @identity.ContentSeed::compose(
              "merge_control",
              [left.seed, right_seed],
              s => s,
            ),
          }
        }
        Combine(_) => {
          let right = self.compile_control_tree(values, control, signal_source)
          {
            op: self.emit(OpModCtrl(left.op, right.op)),
            seed: vm_compose_seed("merge_control", [left, right]),
          }
        }
      }
    }
  }
}

///|
fn compute_point_fanout(
  ops : Array[VmOp],
  children : Array[Int32],
  node : Int32,
) -> Int64 {
  match ops[node] {
    OpSilence => 0L
    OpVoice(_)
    | OpPlay(_, _, _)
    | OpCtrlVal(_, _)
    | OpCtrlBus(_, _)
    | OpSliceIdx(_, _) => 1L
    OpStack(s, len) => {
      let mut sum = 0L
      for i in 0..<len {
        sum += compute_point_fanout(ops, children, children[s + i])
      }
      sum
    }
    OpWeighted(s, len, _) => {
      let mut mx = 0L
      for i in 0..<len {
        let c = compute_point_fanout(ops, children, children[s + i])
        if c > mx {
          mx = c
        }
      }
      mx
    }
    OpEvery(a, b, _) => {
      let ca = compute_point_fanout(ops, children, a)
      let cb = compute_point_fanout(ops, children, b)
      if ca > cb {
        ca
      } else {
        cb
      }
    }
    OpScale(c, _)
    | OpRev(c)
    | OpIter(c, _)
    | OpLoopCycle(c, _, _)
    | OpScramble(c, _, _, _)
    | OpPly(c, _)
    | OpEuclid(c, _)
    | OpDegrade(c, _, _)
    | OpInstruments(c, _)
    | OpSlice(c, _, _, _)
    | OpRef(c, _)
    | OpSetCtrl(c, _, _)
    | OpFollow(c, _, _)
    | OpModCtrl(c, _) => compute_point_fanout(ops, children, c)
  }
}

///|
fn compute_static_cost(
  ops : Array[VmOp],
  children : Array[Int32],
  node : Int32,
) -> Int64 {
  match ops[node] {
    OpSilence | OpVoice(_) | OpCtrlVal(_, _) | OpCtrlBus(_, _) => 0L
    OpPlay(_, _, _) | OpSliceIdx(_, _) => 1L
    OpStack(s, len) | OpWeighted(s, len, _) => {
      let mut sum = 0L
      for i in 0..<len {
        sum += compute_static_cost(ops, children, children[s + i])
      }
      sum
    }
    OpScale(c, f) => {
      let mult = if f.numerator > f.denominator {
        (f.numerator + f.denominator - 1L) / f.denominator
      } else {
        1L
      }
      compute_static_cost(ops, children, c) * mult
    }
    OpRev(c)
    | OpIter(c, _)
    | OpLoopCycle(c, _, _)
    | OpScramble(c, _, _, _)
    | OpDegrade(c, _, _)
    | OpRef(c, _)
    | OpSetCtrl(c, _, _)
    | OpFollow(c, _, _)
    | OpModCtrl(c, _) => compute_static_cost(ops, children, c)
    OpPly(c, n) => compute_static_cost(ops, children, c) * n.to_int64()
    OpEvery(a, b, _) => {
      let ca = compute_static_cost(ops, children, a)
      let cb = compute_static_cost(ops, children, b)
      if ca > cb {
        ca
      } else {
        cb
      }
    }
    OpEuclid(c, r) =>
      compute_static_cost(ops, children, c) * r.pulses().to_int64()
    OpInstruments(c, _) => compute_static_cost(ops, children, c)
    OpSlice(body, idx_root, _, _) => {
      let fan = compute_point_fanout(ops, children, body)
      let mult = if fan > 1L { fan } else { 1L }
      compute_static_cost(ops, children, idx_root) * mult
    }
  }
}

///|
fn max_i32(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a
  } else {
    b
  }
}

///|
/// Verify compile-time nesting budgets (top-down) and exact query-length-
/// independent peak stack depth (bottom-up, accounting for +1 cycle
/// continuation frames and nested point-queries at leaves).
fn verify_budgets(
  ops : Array[VmOp],
  children : Array[Int32],
  node : Int32,
  degrade_depth : Int32,
  voice_depth : Int32,
  ctrl_layer_depth : Int32,
  ref_depth : Int32,
) -> Int32 raise VmCompileError {
  if degrade_depth > MAX_VM_DEGRADES {
    raise DegradeDepthExceeded(degrade_depth)
  }
  if voice_depth > MAX_VM_VOICE_LAYERS {
    raise VoiceDepthExceeded(voice_depth)
  }
  if ctrl_layer_depth > MAX_VM_CTRL_LAYERS {
    raise ControlLayerDepthExceeded(ctrl_layer_depth)
  }
  if ref_depth > MAX_VM_REFS {
    raise RefDepthExceeded(ref_depth)
  }
  let depth = match ops[node] {
    OpSilence
    | OpVoice(_)
    | OpPlay(_, _, _)
    | OpCtrlVal(_, _)
    | OpCtrlBus(_, _)
    | OpSliceIdx(_, _) => 1
    OpStack(s, len) => {
      let mut peak = 1
      for i in 0..<len {
        let d = verify_budgets(
          ops,
          children,
          children[s + i],
          degrade_depth,
          voice_depth,
          ctrl_layer_depth,
          ref_depth,
        )
        // Siblings (len - 1 - i) remain on the stack while child i executes.
        peak = max_i32(peak, len - 1 - i + d)
      }
      peak
    }
    OpWeighted(s, len, _) => {
      let mut peak = 1
      for i in 0..<len {
        let d = verify_budgets(
          ops,
          children,
          children[s + i],
          degrade_depth,
          voice_depth,
          ctrl_layer_depth,
          ref_depth,
        )
        // +1 for multi-cycle continuation frame, plus (len - 1 - i) siblings.
        peak = max_i32(peak, len - i + d)
      }
      peak
    }
    OpScale(c, _) | OpPly(c, _) | OpSetCtrl(c, _, _) | OpFollow(c, _, _) =>
      verify_budgets(
        ops, children, c, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
      )
    OpRev(c) | OpIter(c, _) | OpLoopCycle(c, _, _) =>
      // +1 for multi-cycle continuation frame.
      1 +
      verify_budgets(
        ops, children, c, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
      )
    OpScramble(c, slots, _, _) => {
      let d = verify_budgets(
        ops, children, c, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
      )
      // +1 for continuation frame + (slots - 1) remaining slots.
      slots.to_int() + d
    }
    OpEuclid(c, r) => {
      let d = verify_budgets(
        ops, children, c, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
      )
      let p = r.pulses()
      // +1 for continuation frame + remaining pulses.
      1 + (if p > 1 { p - 1 } else { 0 }) + d
    }
    OpEvery(a, b, _) =>
      // +1 for multi-cycle continuation frame.
      1 +
      max_i32(
        verify_budgets(
          ops, children, a, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
        ),
        verify_budgets(
          ops, children, b, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
        ),
      )
    OpDegrade(c, _, _) =>
      verify_budgets(
        ops,
        children,
        c,
        degrade_depth + 1,
        voice_depth,
        ctrl_layer_depth,
        ref_depth,
      )
    OpRef(c, _) =>
      verify_budgets(
        ops,
        children,
        c,
        degrade_depth,
        voice_depth,
        ctrl_layer_depth,
        ref_depth + 1,
      )
    OpInstruments(c, v) => {
      let main_d = verify_budgets(
        ops,
        children,
        c,
        degrade_depth,
        voice_depth + 1,
        ctrl_layer_depth,
        ref_depth,
      )
      let v_d = verify_budgets(ops, children, v, 0, 0, 0, 0)
      main_d + v_d
    }
    OpModCtrl(c, ctrl_root) => {
      let main_d = verify_budgets(
        ops,
        children,
        c,
        degrade_depth,
        voice_depth,
        ctrl_layer_depth + 1,
        ref_depth,
      )
      let ctrl_d = verify_budgets(ops, children, ctrl_root, 0, 0, 0, 0)
      main_d + ctrl_d
    }
    OpSlice(body, idx_root, _, _) => {
      let idx_d = verify_budgets(
        ops, children, idx_root, degrade_depth, voice_depth, ctrl_layer_depth, ref_depth,
      )
      let body_d = verify_budgets(ops, children, body, 0, 0, 0, 0)
      idx_d + body_d
    }
  }
  if depth > MAX_VM_FRAMES {
    raise StackDepthExceeded(depth)
  }
  depth
}

///|
/// Compile a `PatternExpr` into a flat, verified `VmProgram`.
pub fn VmProgram::compile(
  expr : PatternExpr,
  anchors? : SourceAnchors,
) -> VmProgram raise VmCompileError {
  let compiler = VmCompiler(anchors)
  let root = compiler.compile_expr(expr)
  ignore(verify_budgets(compiler.ops, compiler.children, root.op, 0, 0, 0, 0))
  let cost = compute_static_cost(compiler.ops, compiler.children, root.op)
  {
    ops: ReadOnlyArray::from_array(compiler.ops),
    children: ReadOnlyArray::from_array(compiler.children),
    weights: ReadOnlyArray::from_array(compiler.weights),
    sounds: ReadOnlyArray::from_array(compiler.sounds),
    control_keys: ReadOnlyArray::from_array(compiler.control_keys),
    buses: ReadOnlyArray::from_array(compiler.buses),
    atoms: ReadOnlyArray::from_array(compiler.atoms),
    refs: ReadOnlyArray::from_array(compiler.refs),
    op_count: compiler.ops.length(),
    static_cost_per_cycle: cost,
    mode: VmLoop(root.op),
  }
}

///|
/// Compile a multi-section song arrangement into a single flat `VmProgram`.
pub fn VmProgram::compile_song(
  sections : ArrayView[VmSongSection],
  duration : @time.Rational,
  repeat~ : Bool = false,
  anchors? : SourceAnchors,
) -> VmProgram raise VmCompileError {
  let compiler = VmCompiler(anchors)
  let compiled_sections : Array[VmSection] = []
  let mut max_cost = 0L
  for section in sections {
    let root = compiler.compile_expr(section.root)
    ignore(verify_budgets(compiler.ops, compiler.children, root.op, 0, 0, 0, 0))
    let c = compute_static_cost(compiler.ops, compiler.children, root.op)
    if c > max_cost {
      max_cost = c
    }
    compiled_sections.push({
      start: section.start,
      end: section.end,
      rate: section.rate.factor(),
      root: root.op,
    })
  }
  {
    ops: ReadOnlyArray::from_array(compiler.ops),
    children: ReadOnlyArray::from_array(compiler.children),
    weights: ReadOnlyArray::from_array(compiler.weights),
    sounds: ReadOnlyArray::from_array(compiler.sounds),
    control_keys: ReadOnlyArray::from_array(compiler.control_keys),
    buses: ReadOnlyArray::from_array(compiler.buses),
    atoms: ReadOnlyArray::from_array(compiler.atoms),
    refs: ReadOnlyArray::from_array(compiler.refs),
    op_count: compiler.ops.length(),
    static_cost_per_cycle: max_cost,
    mode: VmSong(ReadOnlyArray::from_array(compiled_sections), duration, repeat),
  }
}

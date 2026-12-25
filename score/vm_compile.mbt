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
  expr_memo : Map[PatternExpr, CompiledNode]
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
    expr_memo: Map([]),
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
fn VmCompiler::compile_structure(
  self : VmCompiler,
  structure : PatternStructure[CompiledNode],
) -> CompiledNode {
  let seed = seed_structure(structure.map(n => n.seed))
  let op = match structure {
    Silence => self.emit(OpSilence)
    Sequence(items) => {
      let len = items.length()
      if len == 0 {
        self.emit(OpSilence)
      } else {
        let ids : Array[Int32] = []
        let ws : Array[Int32] = []
        for item in items {
          ids.push(item.op)
          ws.push(1)
        }
        let start = self.push_children(ids, ws)
        self.emit(OpWeighted(start, len, len))
      }
    }
    Stack([only]) => only.op
    Stack(items) => {
      let len = items.length()
      if len == 0 {
        self.emit(OpSilence)
      } else {
        let ids : Array[Int32] = []
        let ws : Array[Int32] = []
        for item in items {
          ids.push(item.op)
          ws.push(1)
        }
        let start = self.push_children(ids, ws)
        self.emit(OpStack(start, len))
      }
    }
    Weighted(slots) => {
      let members = slots.members()
      let slot_weights = slots.weights()
      let len = members.length()
      if len == 0 {
        self.emit(OpSilence)
      } else {
        let ids : Array[Int32] = []
        let ws : Array[Int32] = []
        let mut total = 0
        for i in 0..<len {
          ids.push(members[i].op)
          ws.push(slot_weights[i])
          total += slot_weights[i]
        }
        let start = self.push_children(ids, ws)
        self.emit(OpWeighted(start, len, total))
      }
    }
    Reverse(child) => self.emit(OpRev(child.op))
    Fast(child, scale) => {
      let factor = scale.factor()
      if factor == @time.Rational::one() {
        child.op
      } else {
        self.emit(OpScale(child.op, factor))
      }
    }
    Slow(child, scale) => {
      let factor = scale.factor()
      if factor == @time.Rational::one() {
        child.op
      } else {
        self.emit(OpScale(child.op, factor.reciprocal()))
      }
    }
    Iter(child, cycles) =>
      if cycles.count == 1 {
        child.op
      } else {
        self.emit(OpIter(child.op, cycles.count.to_int64()))
      }
    LoopCycle(child, loop_span) =>
      self.emit(
        OpLoopCycle(
          child.op,
          loop_span.start.to_int64(),
          loop_span.cycles.count.to_int64(),
        ),
      )
    Scramble(child, scramble) =>
      if scramble.is_identity() {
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
    Ply(child, count) => {
      let n = count.value()
      if n == 1 {
        child.op
      } else {
        self.emit(OpPly(child.op, n))
      }
    }
    Euclid(child, rhythm) => self.emit(OpEuclid(child.op, rhythm))
    Degrade(child, probability, step) => {
      let rng_seed = degrade_rng_seed(child.seed, step)
      if probability.value() <= 0.0 {
        child.op
      } else if probability.value() >= 1.0 {
        self.emit(OpSilence)
      } else {
        self.emit(OpDegrade(child.op, rng_seed, probability.u53_threshold()))
      }
    }
    Every(left, right, cycles) =>
      self.emit(OpEvery(left.op, right.op, cycles.count.to_int64()))
  }
  { op, seed, }
}

///|
fn VmCompiler::compile_voice_tree(
  self : VmCompiler,
  tree : PatternTree[@sound.Sound],
) -> CompiledNode {
  tree.fold(combine=s => self.compile_structure(s), leaf=sound => {
    let sid = self.intern_sound(sound)
    { op: self.emit(OpVoice(sid)), seed: seed_voice_leaf(sound), }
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
      seed: seed_slice_leaf(count, index),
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
        { op, seed: seed_control_value(control, val), }
      }
      Signal(shape, low~, high~, rate~) => {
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
        { op, seed: seed_signal_leaf(control, shape, low, high, rate), }
      }
    }
  })
}

///|
fn VmCompiler::compile_expr(
  self : VmCompiler,
  expr : PatternExpr,
) -> CompiledNode raise VmCompileError {
  match self.expr_memo.get(expr) {
    Some(cached) => return cached
    None => ()
  }
  let atom_idx = self.intern_atom(self.anchors.bind(a => a.atom_for(expr)))
  let compiled : CompiledNode = match expr.kind {
    Combine(structure) =>
      self.compile_structure(structure.map(child => self.compile_expr(child)))
    Play(note) => {
      let sid = self.intern_sound(note.sound)
      {
        op: self.emit(OpPlay(sid, note.pitch, atom_idx)),
        seed: seed_note(note),
      }
    }
    Chord(sound, notes) => {
      let sid = self.intern_sound(sound)
      let seed = seed_chord(notes)
      if notes.is_empty() {
        { op: self.emit(OpSilence), seed, }
      } else {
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
    }
    Reference(node_id, child, label~) => {
      let inner = self.compile_expr(child)
      let binding = self.anchors.bind(a => a.binding_for(expr))
      let ref_idx = self.refs.length()
      self.refs.push({ node_id, label, binding, })
      { op: self.emit(OpRef(inner.op, ref_idx)), seed: inner.seed, }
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
        seed: seed_jux(left.seed, right.seed),
      }
    }
    Instruments(base, voices) => {
      let left = self.compile_expr(base)
      let right = self.compile_voice_tree(voices)
      {
        op: self.emit(OpInstruments(left.op, right.op)),
        seed: seed_instruments(left.seed, right.seed),
      }
    }
    Slice(base, indices, count) => {
      let left = self.compile_expr(base)
      let right = self.compile_slice_tree(indices, count)
      let begin_slot = self.intern_control(Begin)
      let end_slot = self.intern_control(End)
      {
        op: self.emit(OpSlice(left.op, right.op, begin_slot, end_slot)),
        seed: seed_slice(left.seed, right.seed, count),
      }
    }
    SetControl(child, control, value) => {
      let inner = self.compile_expr(child)
      let mut op = inner.op
      for key in control.keys() {
        let slot = self.intern_control(key)
        op = self.emit(OpSetCtrl(op, slot, value))
      }
      { op, seed: seed_set_control(inner.seed, control, value), }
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
          let right_seed = seed_control_value(control, val)
          { op, seed: seed_modulate_control(left.seed, right_seed, control), }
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
          let right_seed = seed_signal_leaf(control, shape, low, high, rate)
          { op, seed: seed_modulate_control(left.seed, right_seed, control), }
        }
        Combine(_) => {
          let right = self.compile_control_tree(values, control, signal_source)
          {
            op: self.emit(OpModCtrl(left.op, right.op)),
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
fn compute_point_fanout(
  ops : Array[VmOp],
  children : Array[Int32],
  memo : Array[Int64],
  node : Int32,
) -> Int64 {
  let cached = memo[node]
  if cached >= 0L {
    return cached
  }
  let res = match ops[node] {
    OpSilence => 0L
    OpVoice(_)
    | OpPlay(_, _, _)
    | OpCtrlVal(_, _)
    | OpCtrlBus(_, _)
    | OpSliceIdx(_, _) => 1L
    OpStack(s, len) => {
      let mut sum = 0L
      for i in 0..<len {
        sum += compute_point_fanout(ops, children, memo, children[s + i])
      }
      sum
    }
    OpWeighted(s, len, _) => {
      let mut mx = 0L
      for i in 0..<len {
        let c = compute_point_fanout(ops, children, memo, children[s + i])
        if c > mx {
          mx = c
        }
      }
      mx
    }
    OpEvery(a, b, _) => {
      let ca = compute_point_fanout(ops, children, memo, a)
      let cb = compute_point_fanout(ops, children, memo, b)
      if ca > cb {
        ca
      } else {
        cb
      }
    }
    OpSlice(body, idx_root, _, _) => {
      let bf = compute_point_fanout(ops, children, memo, body)
      let idf = compute_point_fanout(ops, children, memo, idx_root)
      bf * idf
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
    | OpRef(c, _)
    | OpSetCtrl(c, _, _)
    | OpFollow(c, _, _)
    | OpModCtrl(c, _) => compute_point_fanout(ops, children, memo, c)
  }
  memo[node] = res
  res
}

///|
fn rate_ceil(f : @time.Rational) -> Int64 {
  if f.numerator > f.denominator {
    (f.numerator + f.denominator - 1L) / f.denominator
  } else {
    1L
  }
}

///|
fn compute_static_cost(
  ops : Array[VmOp],
  children : Array[Int32],
  cost_memo : Array[Int64],
  fan_memo : Array[Int64],
  node : Int32,
) -> Int64 {
  let cached = cost_memo[node]
  if cached >= 0L {
    return cached
  }
  let res = match ops[node] {
    OpSilence | OpVoice(_) | OpCtrlVal(_, _) | OpCtrlBus(_, _) => 0L
    OpPlay(_, _, _) | OpSliceIdx(_, _) => 1L
    OpStack(s, len) | OpWeighted(s, len, _) => {
      let mut sum = 0L
      for i in 0..<len {
        sum += compute_static_cost(
          ops,
          children,
          cost_memo,
          fan_memo,
          children[s + i],
        )
      }
      sum
    }
    OpScale(c, f) =>
      compute_static_cost(ops, children, cost_memo, fan_memo, c) * rate_ceil(f)
    OpScramble(c, slots, _, _) =>
      compute_static_cost(ops, children, cost_memo, fan_memo, c) * slots
    OpRev(c)
    | OpIter(c, _)
    | OpLoopCycle(c, _, _)
    | OpDegrade(c, _, _)
    | OpRef(c, _)
    | OpSetCtrl(c, _, _)
    | OpFollow(c, _, _)
    | OpModCtrl(c, _)
    | OpInstruments(c, _) =>
      compute_static_cost(ops, children, cost_memo, fan_memo, c)
    OpPly(c, n) =>
      compute_static_cost(ops, children, cost_memo, fan_memo, c) * n.to_int64()
    OpEvery(a, b, _) => {
      let ca = compute_static_cost(ops, children, cost_memo, fan_memo, a)
      let cb = compute_static_cost(ops, children, cost_memo, fan_memo, b)
      if ca > cb {
        ca
      } else {
        cb
      }
    }
    OpEuclid(c, r) =>
      compute_static_cost(ops, children, cost_memo, fan_memo, c) *
      r.pulses().to_int64()
    OpSlice(body, idx_root, _, _) => {
      let fan = compute_point_fanout(ops, children, fan_memo, body)
      let mult = if fan > 1L { fan } else { 1L }
      compute_static_cost(ops, children, cost_memo, fan_memo, idx_root) * mult
    }
  }
  cost_memo[node] = res
  res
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
#valtype
priv struct NodeBudget {
  degrades : Int32
  voices : Int32
  ctrls : Int32
  refs : Int32
  stack : Int32
}

///|
/// Bottom-up O(V + E) memoized budget verification over the compiled DAG.
/// Computes exact worst-case nesting depths and query-length-independent peak
/// stack depth (accounting for +1 cycle continuation frames and nested
/// point-queries at leaves).
fn verify_budgets(
  ops : Array[VmOp],
  children : Array[Int32],
  memo : Array[NodeBudget?],
  node : Int32,
) -> NodeBudget raise VmCompileError {
  match memo[node] {
    Some(b) => return b
    None => ()
  }
  let res : NodeBudget = match ops[node] {
    OpSilence
    | OpVoice(_)
    | OpPlay(_, _, _)
    | OpCtrlVal(_, _)
    | OpCtrlBus(_, _)
    | OpSliceIdx(_, _) =>
      { degrades: 0, voices: 0, ctrls: 0, refs: 0, stack: 1, }
    OpStack(s, len) => {
      let mut deg = 0
      let mut voi = 0
      let mut ctr = 0
      let mut rfs = 0
      let mut peak = 1
      for i in 0..<len {
        let b = verify_budgets(ops, children, memo, children[s + i])
        deg = max_i32(deg, b.degrades)
        voi = max_i32(voi, b.voices)
        ctr = max_i32(ctr, b.ctrls)
        rfs = max_i32(rfs, b.refs)
        peak = max_i32(peak, len - 1 - i + b.stack)
      }
      { degrades: deg, voices: voi, ctrls: ctr, refs: rfs, stack: peak, }
    }
    OpWeighted(s, len, _) => {
      let mut deg = 0
      let mut voi = 0
      let mut ctr = 0
      let mut rfs = 0
      let mut peak = 1
      for i in 0..<len {
        let b = verify_budgets(ops, children, memo, children[s + i])
        deg = max_i32(deg, b.degrades)
        voi = max_i32(voi, b.voices)
        ctr = max_i32(ctr, b.ctrls)
        rfs = max_i32(rfs, b.refs)
        // +1 for multi-cycle continuation frame, plus (len - 1 - i) siblings.
        peak = max_i32(peak, len - i + b.stack)
      }
      { degrades: deg, voices: voi, ctrls: ctr, refs: rfs, stack: peak, }
    }
    OpScale(c, _) | OpPly(c, _) => verify_budgets(ops, children, memo, c)
    OpRev(c) | OpIter(c, _) | OpLoopCycle(c, _, _) => {
      let b = verify_budgets(ops, children, memo, c)
      { ..b, stack: 1 + b.stack, }
    }
    OpScramble(c, slots, _, _) => {
      let b = verify_budgets(ops, children, memo, c)
      { ..b, stack: slots.to_int() + b.stack, }
    }
    OpEuclid(c, r) => {
      let b = verify_budgets(ops, children, memo, c)
      let p = r.pulses()
      { ..b, stack: 1 + (if p > 1 { p - 1 } else { 0 }) + b.stack, }
    }
    OpEvery(a, b_node, _) => {
      let ba = verify_budgets(ops, children, memo, a)
      let bb = verify_budgets(ops, children, memo, b_node)
      {
        degrades: max_i32(ba.degrades, bb.degrades),
        voices: max_i32(ba.voices, bb.voices),
        ctrls: max_i32(ba.ctrls, bb.ctrls),
        refs: max_i32(ba.refs, bb.refs),
        stack: 1 + max_i32(ba.stack, bb.stack),
      }
    }
    OpDegrade(c, _, _) => {
      let b = verify_budgets(ops, children, memo, c)
      { ..b, degrades: b.degrades + 1, }
    }
    OpRef(c, _) => {
      let b = verify_budgets(ops, children, memo, c)
      { ..b, refs: b.refs + 1, }
    }
    OpSetCtrl(c, _, _) | OpFollow(c, _, _) => {
      let b = verify_budgets(ops, children, memo, c)
      { ..b, ctrls: b.ctrls + 1, }
    }
    OpInstruments(c, v) => {
      let bc = verify_budgets(ops, children, memo, c)
      let bv = verify_budgets(ops, children, memo, v)
      { ..bc, voices: bc.voices + 1, stack: bc.stack + bv.stack, }
    }
    OpModCtrl(c, ctrl_root) => {
      let bc = verify_budgets(ops, children, memo, c)
      let br = verify_budgets(ops, children, memo, ctrl_root)
      { ..bc, ctrls: bc.ctrls + 1, stack: bc.stack + br.stack, }
    }
    OpSlice(body, idx_root, _, _) => {
      let bi = verify_budgets(ops, children, memo, idx_root)
      let bb = verify_budgets(ops, children, memo, body)
      {
        degrades: max_i32(bi.degrades, bb.degrades),
        voices: max_i32(bi.voices, bb.voices),
        ctrls: 2 + bi.ctrls + bb.ctrls,
        refs: bi.refs + bb.refs,
        stack: bi.stack + bb.stack,
      }
    }
  }
  if res.degrades > MAX_VM_DEGRADES {
    raise DegradeDepthExceeded(res.degrades)
  }
  if res.voices > MAX_VM_VOICE_LAYERS {
    raise VoiceDepthExceeded(res.voices)
  }
  if res.ctrls > MAX_VM_CTRL_LAYERS {
    raise ControlLayerDepthExceeded(res.ctrls)
  }
  if res.refs > MAX_VM_REFS {
    raise RefDepthExceeded(res.refs)
  }
  if res.stack > MAX_VM_FRAMES {
    raise StackDepthExceeded(res.stack)
  }
  memo[node] = Some(res)
  res
}

///|
/// Compile a `PatternExpr` into a flat, verified `VmProgram`.
#internal(score_compilation)
pub fn VmProgram::compile(
  expr : PatternExpr,
  anchors? : SourceAnchors,
) -> VmProgram raise VmCompileError {
  let compiler = VmCompiler(anchors)
  let root = compiler.compile_expr(expr)
  let n_ops = compiler.ops.length()
  let budget_memo : Array[NodeBudget?] = Array::make(n_ops, None)
  ignore(verify_budgets(compiler.ops, compiler.children, budget_memo, root.op))
  let cost_memo = Array::make(n_ops, -1L)
  let fan_memo = Array::make(n_ops, -1L)
  let cost = compute_static_cost(
    compiler.ops,
    compiler.children,
    cost_memo,
    fan_memo,
    root.op,
  )
  {
    ops: ReadOnlyArray::from_array(compiler.ops),
    children: ReadOnlyArray::from_array(compiler.children),
    weights: ReadOnlyArray::from_array(compiler.weights),
    sounds: ReadOnlyArray::from_array(compiler.sounds),
    control_keys: ReadOnlyArray::from_array(compiler.control_keys),
    buses: ReadOnlyArray::from_array(compiler.buses),
    atoms: ReadOnlyArray::from_array(compiler.atoms),
    refs: ReadOnlyArray::from_array(compiler.refs),
    op_count: n_ops,
    static_cost_per_cycle: cost,
    mode: VmLoop(root.op),
  }
}

///|
/// Compile a multi-section song arrangement into a single flat `VmProgram`.
#internal(score_compilation)
pub fn VmProgram::compile_song(
  sections : ArrayView[VmSongSection],
  duration : @time.Rational,
  repeat~ : Bool = false,
  anchors? : SourceAnchors,
) -> VmProgram raise VmCompileError {
  let compiler = VmCompiler(anchors)
  let compiled_sections : Array[VmSection] = []
  for section in sections {
    let root = compiler.compile_expr(section.root)
    compiled_sections.push({
      start: section.start,
      end: section.end,
      rate: section.rate.factor(),
      root: root.op,
    })
  }
  let n_ops = compiler.ops.length()
  let budget_memo : Array[NodeBudget?] = Array::make(n_ops, None)
  let cost_memo = Array::make(n_ops, -1L)
  let fan_memo = Array::make(n_ops, -1L)
  let mut max_cost = 0L
  for sec in compiled_sections {
    ignore(
      verify_budgets(compiler.ops, compiler.children, budget_memo, sec.root),
    )
    let c = compute_static_cost(
        compiler.ops,
        compiler.children,
        cost_memo,
        fan_memo,
        sec.root,
      ) *
      rate_ceil(sec.rate)
    if c > max_cost {
      max_cost = c
    }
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
    op_count: n_ops,
    static_cost_per_cycle: max_cost,
    mode: VmSong(ReadOnlyArray::from_array(compiled_sections), duration, repeat),
  }
}

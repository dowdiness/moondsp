///|
priv struct VmCompiler {
  ops : Array[VmOp]
  children : Array[OpId]
  weights : Array[Int32]
  sounds : Array[@sound.Sound]
  control_keys : Array[@control.Control]
  control_index : Map[@control.Control, CtrlSlot]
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
fn VmCompiler::emit(self : VmCompiler, op : VmOp) -> OpId {
  let id = OpId(self.ops.length())
  self.ops.push(op)
  id
}

///|
fn VmCompiler::intern_sound(self : VmCompiler, sound : @sound.Sound) -> SoundId {
  for i in 0..<self.sounds.length() {
    if self.sounds[i] == sound {
      return SoundId(i)
    }
  }
  let id = SoundId(self.sounds.length())
  self.sounds.push(sound)
  id
}

///|
fn VmCompiler::intern_control(
  self : VmCompiler,
  key : @control.Control,
) -> CtrlSlot raise VmCompileError {
  match self.control_index.get(key) {
    Some(slot) => slot
    None => {
      let id = self.control_keys.length()
      if id >= MAX_VM_CONTROLS {
        raise ControlLimitExceeded(id + 1)
      }
      let slot = CtrlSlot(id)
      self.control_keys.push(key)
      self.control_index[key] = slot
      slot
    }
  }
}

///|
fn VmCompiler::intern_atom(
  self : VmCompiler,
  atom : @identity.SourceAtomId?,
) -> AtomId {
  match atom {
    None => AtomId::none()
    Some(id) => {
      let idx = AtomId(self.atoms.length())
      self.atoms.push(id)
      idx
    }
  }
}

///|
fn VmCompiler::push_children(
  self : VmCompiler,
  ids : Array[OpId],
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
  op : OpId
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
        let ids : Array[OpId] = []
        let ws : Array[Int32] = []
        for item in items {
          ids.push(item.op)
          ws.push(1)
        }
        let start = self.push_children(ids, ws)
        self.emit(OpWeighted(start~, len~, total_weight=len))
      }
    }
    Stack([only]) => only.op
    Stack(items) => {
      let len = items.length()
      if len == 0 {
        self.emit(OpSilence)
      } else {
        let ids : Array[OpId] = []
        let ws : Array[Int32] = []
        for item in items {
          ids.push(item.op)
          ws.push(1)
        }
        let start = self.push_children(ids, ws)
        self.emit(OpStack(start~, len~))
      }
    }
    Weighted(slots) => {
      let members = slots.members()
      let slot_weights = slots.weights()
      let len = members.length()
      if len == 0 {
        self.emit(OpSilence)
      } else {
        let ids : Array[OpId] = []
        let ws : Array[Int32] = []
        let mut total = 0
        for i in 0..<len {
          ids.push(members[i].op)
          ws.push(slot_weights[i])
          total += slot_weights[i]
        }
        let start = self.push_children(ids, ws)
        self.emit(OpWeighted(start~, len~, total_weight=total))
      }
    }
    Reverse(child) => self.emit(OpRev(child=child.op))
    Fast(child, scale) => {
      let factor = scale.factor()
      if factor == @time.Rational::one() {
        child.op
      } else {
        self.emit(OpScale(child=child.op, factor~))
      }
    }
    Slow(child, scale) => {
      let factor = scale.factor()
      if factor == @time.Rational::one() {
        child.op
      } else {
        self.emit(OpScale(child=child.op, factor=factor.reciprocal()))
      }
    }
    Iter(child, cycles) =>
      if cycles.count == 1 {
        child.op
      } else {
        self.emit(OpIter(child=child.op, cycles=cycles.count.to_int64()))
      }
    LoopCycle(child, loop_span) =>
      self.emit(
        OpLoopCycle(
          child=child.op,
          start=loop_span.start.to_int64(),
          cycles=loop_span.cycles.count.to_int64(),
        ),
      )
    Scramble(child, scramble) =>
      if scramble.is_identity() {
        child.op
      } else {
        self.emit(
          OpScramble(
            child=child.op,
            slots=scramble.slots.to_int64(),
            threshold=scramble.probability.u53_threshold(),
            seed=scramble.seed,
          ),
        )
      }
    Ply(child, count) => {
      let n = count.value()
      if n == 1 {
        child.op
      } else {
        self.emit(OpPly(child=child.op, count=n))
      }
    }
    Euclid(child, rhythm) => self.emit(OpEuclid(child=child.op, rhythm~))
    Degrade(child, probability, step) => {
      let rng_seed = degrade_rng_seed(child.seed, step)
      if probability.value() <= 0.0 {
        child.op
      } else if probability.value() >= 1.0 {
        self.emit(OpSilence)
      } else {
        self.emit(
          OpDegrade(
            child=child.op,
            seed=rng_seed,
            threshold=probability.u53_threshold(),
          ),
        )
      }
    }
    Every(left, right, cycles) =>
      self.emit(
        OpEvery(base=left.op, alt=right.op, cycles=cycles.count.to_int64()),
      )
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
    { op: self.emit(OpVoice(sound=sid)), seed: seed_voice_leaf(sound), }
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
      op: self.emit(OpSliceIdx(begin~, end~)),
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
  let slots : Array[(CtrlSlot, @control.Control)] = []
  for key in keys {
    slots.push((self.intern_control(key), key))
  }
  tree.fold(combine=s => self.compile_structure(s), leaf=input => {
    match input {
      Value(val) => {
        let leaf_ops : Array[OpId] = []
        let ws : Array[Int32] = []
        for item in slots {
          let (slot, _) = item
          leaf_ops.push(self.emit(OpCtrlVal(slot~, value=val)))
          ws.push(1)
        }
        let op = match leaf_ops {
          [only] => only
          _ => {
            let start = self.push_children(leaf_ops, ws)
            self.emit(OpStack(start~, len=leaf_ops.length()))
          }
        }
        { op, seed: seed_control_value(control, val), }
      }
      Signal(shape, low~, high~, rate~) => {
        let leaf_ops : Array[OpId] = []
        let ws : Array[Int32] = []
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
          leaf_ops.push(self.emit(OpCtrlBus(slot~, bus~)))
          ws.push(1)
        }
        let op = match leaf_ops {
          [only] => only
          _ => {
            let start = self.push_children(leaf_ops, ws)
            self.emit(OpStack(start~, len=leaf_ops.length()))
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
  let atom = self.intern_atom(self.anchors.bind(a => a.atom_for(expr)))
  let compiled : CompiledNode = match expr.kind {
    Combine(structure) =>
      self.compile_structure(structure.map(child => self.compile_expr(child)))
    Play(note) => {
      let sound = self.intern_sound(note.sound)
      {
        op: self.emit(OpPlay(sound~, pitch=note.pitch, atom~)),
        seed: seed_note(note),
      }
    }
    Chord(sound_val, notes) => {
      let sound = self.intern_sound(sound_val)
      let seed = seed_chord(notes)
      if notes.is_empty() {
        { op: self.emit(OpSilence), seed, }
      } else {
        let ids : Array[OpId] = []
        let ws : Array[Int32] = []
        for midi in notes {
          ids.push(self.emit(OpPlay(sound~, pitch=midi.to_double(), atom~)))
          ws.push(1)
        }
        let op = if ids.length() == 1 {
          ids[0]
        } else {
          let start = self.push_children(ids, ws)
          self.emit(OpStack(start~, len=ids.length()))
        }
        { op, seed, }
      }
    }
    Reference(node_id, child, label~) => {
      let inner = self.compile_expr(child)
      let binding = self.anchors.bind(a => a.binding_for(expr))
      let ref_id = RefId(self.refs.length())
      self.refs.push({ node_id, label, binding, })
      { op: self.emit(OpRef(child=inner.op, ref_id~)), seed: inner.seed, }
    }
    Jux(base, changed) => {
      let left = self.compile_expr(base)
      let right = self.compile_expr(changed)
      let pan_slot = self.intern_control(Pan)
      let left_pan = self.emit(
        OpSetCtrl(child=left.op, slot=pan_slot, value=-1.0),
      )
      let right_pan = self.emit(
        OpSetCtrl(child=right.op, slot=pan_slot, value=1.0),
      )
      let start = self.push_children([left_pan, right_pan], [1, 1])
      {
        op: self.emit(OpStack(start~, len=2)),
        seed: seed_jux(left.seed, right.seed),
      }
    }
    Instruments(base, voices) => {
      let left = self.compile_expr(base)
      let right = self.compile_voice_tree(voices)
      {
        op: self.emit(OpInstruments(child=left.op, voices=right.op)),
        seed: seed_instruments(left.seed, right.seed),
      }
    }
    Slice(base, indices, count) => {
      let left = self.compile_expr(base)
      let right = self.compile_slice_tree(indices, count)
      let begin_slot = self.intern_control(Begin)
      let end_slot = self.intern_control(End)
      {
        op: self.emit(
          OpSlice(body=left.op, idx=right.op, begin_slot~, end_slot~),
        ),
        seed: seed_slice(left.seed, right.seed, count),
      }
    }
    SetControl(child, control, value) => {
      let inner = self.compile_expr(child)
      let mut op = inner.op
      for key in control.keys() {
        let slot = self.intern_control(key)
        op = self.emit(OpSetCtrl(child=op, slot~, value~))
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
            op = self.emit(OpSetCtrl(child=op, slot~, value=val))
          }
          let right_seed = seed_control_value(control, val)
          { op, seed: seed_modulate_control(left.seed, right_seed, control), }
        }
        Leaf(Signal(shape, low~, high~, rate~)) => {
          let mut op = left.op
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
            op = self.emit(OpFollow(child=op, slot~, bus~))
          }
          let right_seed = seed_signal_leaf(control, shape, low, high, rate)
          { op, seed: seed_modulate_control(left.seed, right_seed, control), }
        }
        Combine(_) => {
          let right = self.compile_control_tree(values, control, signal_source)
          {
            op: self.emit(OpModCtrl(child=left.op, ctrl=right.op)),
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
fn rate_ceil(f : @time.Rational) -> Int64 {
  if f.numerator > f.denominator {
    (f.numerator + f.denominator - 1L) / f.denominator
  } else {
    1L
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
#valtype
priv struct NodeBudget {
  degrades : Int32
  voices : Int32
  ctrls : Int32
  refs : Int32
  stack : Int32
}

///|
/// Bottom-up O(V + E) memoized budget verification and worst-case per-cycle
/// event cost analysis over the compiled DAG. Uses `letrec` closures over the
/// immutable compiler tables so recursive traversals carry zero boilerplate.
fn VmCompiler::verify_and_cost(
  self : VmCompiler,
  roots : Array[(OpId, @time.Rational)],
) -> Int64 raise VmCompileError {
  let ops = self.ops
  let children = self.children
  let n_ops = ops.length()
  let budget_memo : Array[NodeBudget?] = Array::make(n_ops, None)
  let fan_memo = Array::make(n_ops, -1L)
  let cost_memo = Array::make(n_ops, -1L)

  letrec verify = fn(node : OpId) -> NodeBudget raise VmCompileError {
    match budget_memo[node.0] {
      Some(b) => return b
      None => ()
    }
    let res : NodeBudget = match ops[node.0] {
      OpSilence
      | OpVoice(..)
      | OpPlay(..)
      | OpCtrlVal(..)
      | OpCtrlBus(..)
      | OpSliceIdx(..) =>
        { degrades: 0, voices: 0, ctrls: 0, refs: 0, stack: 1, }
      OpStack(start~, len~) => {
        let mut deg = 0
        let mut voi = 0
        let mut ctr = 0
        let mut rfs = 0
        let mut peak = 1
        for i in 0..<len {
          let b = verify(children[start + i])
          deg = max_i32(deg, b.degrades)
          voi = max_i32(voi, b.voices)
          ctr = max_i32(ctr, b.ctrls)
          rfs = max_i32(rfs, b.refs)
          peak = max_i32(peak, len - 1 - i + b.stack)
        }
        { degrades: deg, voices: voi, ctrls: ctr, refs: rfs, stack: peak, }
      }
      OpWeighted(start~, len~, ..) => {
        let mut deg = 0
        let mut voi = 0
        let mut ctr = 0
        let mut rfs = 0
        let mut peak = 1
        for i in 0..<len {
          let b = verify(children[start + i])
          deg = max_i32(deg, b.degrades)
          voi = max_i32(voi, b.voices)
          ctr = max_i32(ctr, b.ctrls)
          rfs = max_i32(rfs, b.refs)
          // +1 for multi-cycle continuation frame, plus (len - 1 - i) siblings.
          peak = max_i32(peak, len - i + b.stack)
        }
        { degrades: deg, voices: voi, ctrls: ctr, refs: rfs, stack: peak, }
      }
      OpScale(child~, ..) | OpPly(child~, ..) => verify(child)
      OpRev(child~) | OpIter(child~, ..) | OpLoopCycle(child~, ..) => {
        let b = verify(child)
        { ..b, stack: 1 + b.stack, }
      }
      OpScramble(child~, slots~, ..) => {
        let b = verify(child)
        { ..b, stack: slots.to_int() + b.stack, }
      }
      OpEuclid(child~, rhythm~) => {
        let b = verify(child)
        let p = rhythm.pulses()
        { ..b, stack: 1 + (if p > 1 { p - 1 } else { 0 }) + b.stack, }
      }
      OpEvery(base~, alt~, ..) => {
        let ba = verify(base)
        let bb = verify(alt)
        {
          degrades: max_i32(ba.degrades, bb.degrades),
          voices: max_i32(ba.voices, bb.voices),
          ctrls: max_i32(ba.ctrls, bb.ctrls),
          refs: max_i32(ba.refs, bb.refs),
          stack: 1 + max_i32(ba.stack, bb.stack),
        }
      }
      OpDegrade(child~, ..) => {
        let b = verify(child)
        { ..b, degrades: b.degrades + 1, }
      }
      OpRef(child~, ..) => {
        let b = verify(child)
        { ..b, refs: b.refs + 1, }
      }
      OpSetCtrl(child~, ..) | OpFollow(child~, ..) => {
        let b = verify(child)
        { ..b, ctrls: b.ctrls + 1, }
      }
      OpInstruments(child~, voices~) => {
        let bc = verify(child)
        let bv = verify(voices)
        { ..bc, voices: bc.voices + 1, stack: bc.stack + bv.stack, }
      }
      OpModCtrl(child~, ctrl~) => {
        let bc = verify(child)
        let br = verify(ctrl)
        { ..bc, ctrls: bc.ctrls + 1, stack: bc.stack + br.stack, }
      }
      OpSlice(body~, idx~, ..) => {
        let bi = verify(idx)
        let bb = verify(body)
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
    budget_memo[node.0] = Some(res)
    res
  }

  letrec point_fanout = fn(node : OpId) -> Int64 {
    let cached = fan_memo[node.0]
    if cached >= 0L {
      return cached
    }
    let res = match ops[node.0] {
      OpSilence => 0L
      OpVoice(..)
      | OpPlay(..)
      | OpCtrlVal(..)
      | OpCtrlBus(..)
      | OpSliceIdx(..) => 1L
      OpStack(start~, len~) => {
        let mut sum = 0L
        for i in 0..<len {
          sum += point_fanout(children[start + i])
        }
        sum
      }
      OpWeighted(start~, len~, ..) => {
        let mut mx = 0L
        for i in 0..<len {
          let c = point_fanout(children[start + i])
          if c > mx {
            mx = c
          }
        }
        mx
      }
      OpEvery(base~, alt~, ..) => {
        let ca = point_fanout(base)
        let cb = point_fanout(alt)
        if ca > cb {
          ca
        } else {
          cb
        }
      }
      OpSlice(body~, idx~, ..) => point_fanout(body) * point_fanout(idx)
      OpScale(child~, ..)
      | OpRev(child~)
      | OpIter(child~, ..)
      | OpLoopCycle(child~, ..)
      | OpScramble(child~, ..)
      | OpPly(child~, ..)
      | OpEuclid(child~, ..)
      | OpDegrade(child~, ..)
      | OpInstruments(child~, ..)
      | OpRef(child~, ..)
      | OpSetCtrl(child~, ..)
      | OpFollow(child~, ..)
      | OpModCtrl(child~, ..) => point_fanout(child)
    }
    fan_memo[node.0] = res
    res
  }
  and static_cost = fn(node : OpId) -> Int64 {
    let cached = cost_memo[node.0]
    if cached >= 0L {
      return cached
    }
    let res = match ops[node.0] {
      OpSilence | OpVoice(..) | OpCtrlVal(..) | OpCtrlBus(..) => 0L
      OpPlay(..) | OpSliceIdx(..) => 1L
      OpStack(start~, len~) | OpWeighted(start~, len~, ..) => {
        let mut sum = 0L
        for i in 0..<len {
          sum += static_cost(children[start + i])
        }
        sum
      }
      OpScale(child~, factor~) => static_cost(child) * rate_ceil(factor)
      OpScramble(child~, slots~, ..) => static_cost(child) * slots
      OpRev(child~)
      | OpIter(child~, ..)
      | OpLoopCycle(child~, ..)
      | OpDegrade(child~, ..)
      | OpRef(child~, ..)
      | OpSetCtrl(child~, ..)
      | OpFollow(child~, ..)
      | OpModCtrl(child~, ..)
      | OpInstruments(child~, ..) => static_cost(child)
      OpPly(child~, count~) => static_cost(child) * count.to_int64()
      OpEvery(base~, alt~, ..) => {
        let ca = static_cost(base)
        let cb = static_cost(alt)
        if ca > cb {
          ca
        } else {
          cb
        }
      }
      OpEuclid(child~, rhythm~) =>
        static_cost(child) * rhythm.pulses().to_int64()
      OpSlice(body~, idx~, ..) => {
        let fan = point_fanout(body)
        let mult = if fan > 1L { fan } else { 1L }
        static_cost(idx) * mult
      }
    }
    cost_memo[node.0] = res
    res
  }

  let mut max_cost = 0L
  for item in roots {
    let (root, rate) = item
    ignore(verify(root))
    let c = static_cost(root) * rate_ceil(rate)
    if c > max_cost {
      max_cost = c
    }
  }
  max_cost
}

///|
fn VmCompiler::finish(
  self : VmCompiler,
  static_cost_per_cycle : Int64,
  mode : VmMode,
) -> VmProgram {
  {
    ops: ReadOnlyArray::from_array(self.ops),
    children: ReadOnlyArray::from_array(self.children),
    weights: ReadOnlyArray::from_array(self.weights),
    sounds: ReadOnlyArray::from_array(self.sounds),
    control_keys: ReadOnlyArray::from_array(self.control_keys),
    buses: ReadOnlyArray::from_array(self.buses),
    atoms: ReadOnlyArray::from_array(self.atoms),
    refs: ReadOnlyArray::from_array(self.refs),
    op_count: self.ops.length(),
    static_cost_per_cycle,
    mode,
  }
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
  let cost = compiler.verify_and_cost([(root.op, @time.Rational::one())])
  compiler.finish(cost, VmLoop(root.op))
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
  let roots : Array[(OpId, @time.Rational)] = []
  for section in sections {
    let root = compiler.compile_expr(section.root)
    let rate = section.rate.factor()
    compiled_sections.push({
      start: section.start,
      end: section.end,
      rate,
      root: root.op,
    })
    roots.push((root.op, rate))
  }
  let max_cost = compiler.verify_and_cost(roots)
  compiler.finish(
    max_cost,
    VmSong(ReadOnlyArray::from_array(compiled_sections), duration, repeat),
  )
}

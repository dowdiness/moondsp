///|
fn rat_add(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise @pattern.QueryError {
  a.add_checked(b) catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
fn rat_sub(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise @pattern.QueryError {
  a.sub_checked(b) catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
fn rat_mul(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise @pattern.QueryError {
  a.mul_checked(b) catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
fn rat_div(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise @pattern.QueryError {
  a.div_checked(b) catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
fn rat_neg(a : @time.Rational) -> @time.Rational raise @pattern.QueryError {
  a.neg_checked() catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
fn rat_checked(
  n : Int64,
  d : Int64,
) -> @time.Rational raise @pattern.QueryError {
  @time.Rational::checked(n, d) catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
/// Zero-allocation overlap check (avoids `Option[#valtype]` boxing on Native C).
fn span_overlaps(a : @time.Span, b : @time.Span) -> Bool {
  a.start < b.end && b.start < a.end
}

///|
/// Zero-allocation intersection of two overlapping spans.
fn span_clip(a : @time.Span, b : @time.Span) -> @time.Span {
  @time.Span(
    if a.start > b.start {
      a.start
    } else {
      b.start
    },
    if a.end < b.end {
      a.end
    } else {
      b.end
    },
  )
}

///|
fn span_shift_q(
  span : @time.Span,
  offset : @time.Rational,
) -> @time.Span raise @pattern.QueryError {
  span.shift(offset) catch {
    _ => raise @pattern.TimeOverflow
  }
}

///|
fn cycle_of_point(pt : @time.Rational, before : Bool) -> Int64 {
  if before && pt.is_integer() {
    pt.numerator - 1L
  } else {
    pt.floor()
  }
}

///|
fn FrameHdr::map_point(
  self : FrameHdr,
  pt : @time.Rational,
) -> @time.Rational raise @pattern.QueryError {
  rat_add(rat_mul(self.scale, pt), self.offset)
}

///|
fn FrameHdr::map_span(
  self : FrameHdr,
  span : @time.Span,
) -> @time.Span raise @pattern.QueryError {
  let a = self.map_point(span.start)
  let b = self.map_point(span.end)
  if self.scale.is_negative() {
    @time.Span(b, a)
  } else {
    @time.Span(a, b)
  }
}

///|
/// Compute the event `whole` span visible to a layer (`Degrade` or
/// `Instruments`) that was entered when `cur.ply == outer_ply`.
/// Layers inside `Ply` see the pre-ply span; layers outside `Ply` see the
/// post-ply subdivided span.
fn ply_sub_span(
  w_out : @time.Span,
  total_ply : Int32,
  kk : Int32,
  outer_ply : Int32,
) -> @time.Span raise @pattern.QueryError {
  if outer_ply >= total_ply {
    return w_out
  }
  let inner_ply = total_ply / outer_ply
  let idx = kk / outer_ply
  let step = rat_div(
    rat_sub(w_out.end, w_out.start),
    @time.Rational::from_int(inner_ply),
  )
  let lo = rat_add(w_out.start, rat_mul(step, @time.Rational::from_int(idx)))
  @time.Span(lo, rat_add(lo, step))
}

///|
fn DegradeEntry::survives(
  self : DegradeEntry,
  out_whole : @time.Span,
) -> Bool raise @pattern.QueryError {
  let edge = if self.scale.is_negative() {
    out_whole.end
  } else {
    out_whole.start
  }
  let local_start = rat_div(rat_sub(edge, self.offset), self.scale)
  @random.draw_pair_u53(
    seed=self.seed,
    first=local_start.numerator,
    second=local_start.denominator,
  ) >=
  self.threshold
}

///|
fn TransformVM::degrades_survive_ply(
  self : TransformVM,
  slot : Int32,
  degrade_len : Int32,
  w_out : @time.Span,
  total_ply : Int32,
  kk : Int32,
) -> Bool raise @pattern.QueryError {
  let base = slot * MAX_VM_DEGRADES
  for d in 0..<degrade_len {
    let entry = self.degrades[base + d]
    let span = ply_sub_span(w_out, total_ply, kk, entry.outer_ply)
    if !entry.survives(span) {
      return false
    }
  }
  true
}

///|
fn TransformVM::point_survives_degrades(
  self : TransformVM,
  scratch : Int32,
  cur : FrameHdr,
) -> Bool raise @pattern.QueryError {
  if cur.degrade_len == 0 {
    return true
  }
  let c = cycle_of_point(cur.query.start, cur.before)
  let w_out = cur.map_span(
    @time.Span(
      @time.Rational::from_int64(c),
      @time.Rational::from_int64(c + 1L),
    ),
  )
  self.degrades_survive_ply(scratch, cur.degrade_len, w_out, 1, 0)
}

///|
fn TransformVM::copy_env(
  self : TransformVM,
  dst_slot : Int32,
  src_slot : Int32,
  hdr : FrameHdr,
) -> Unit {
  if hdr.ctrl_len > 0 {
    let dst_c = dst_slot * MAX_VM_CTRL_LAYERS
    let src_c = src_slot * MAX_VM_CTRL_LAYERS
    for i in 0..<hdr.ctrl_len {
      self.ctrl_ops[dst_c + i] = self.ctrl_ops[src_c + i]
    }
  }
  if hdr.ref_len > 0 {
    let dst_r = dst_slot * MAX_VM_REFS
    let src_r = src_slot * MAX_VM_REFS
    for i in 0..<hdr.ref_len {
      self.ref_ids[dst_r + i] = self.ref_ids[src_r + i]
    }
  }
  if hdr.degrade_len > 0 {
    let dst_d = dst_slot * MAX_VM_DEGRADES
    let src_d = src_slot * MAX_VM_DEGRADES
    for i in 0..<hdr.degrade_len {
      self.degrades[dst_d + i] = self.degrades[src_d + i]
    }
  }
  if hdr.voice_len > 0 {
    let dst_v = dst_slot * MAX_VM_VOICE_LAYERS
    let src_v = src_slot * MAX_VM_VOICE_LAYERS
    for i in 0..<hdr.voice_len {
      self.voices[dst_v + i] = self.voices[src_v + i]
    }
  }
}

///|
fn TransformVM::push_from(
  self : TransformVM,
  scratch : Int32,
  hdr : FrameHdr,
  out : VmOutBuf,
) -> Unit {
  guard self.sp < MAX_VM_FRAMES else {
    out.truncated = true
    return
  }
  let dst = self.sp
  self.frames[dst] = hdr
  self.copy_env(dst, scratch, hdr)
  self.sp = dst + 1
}

///|
/// Push a single continuation frame for any remaining cycles `[next_c, query.end)`
/// so multi-cycle queries and high `Fast` factors use O(tree depth) stack space.
fn TransformVM::push_remaining_cycles(
  self : TransformVM,
  scratch : Int32,
  cur : FrameHdr,
  next_c : Int64,
  out : VmOutBuf,
) -> Unit {
  let next_start = @time.Rational::from_int64(next_c)
  if cur.query.end > next_start {
    self.push_from(
      scratch,
      { ..cur, query: @time.Span(next_start, cur.query.end), },
      out,
    )
  }
}

///|
fn TransformVM::push_subslot(
  self : TransformVM,
  scratch : Int32,
  cur : FrameHdr,
  child : Int32,
  cr : @time.Rational,
  slo : @time.Rational,
  shi : @time.Rational,
  wi : Int64,
  tw : Int64,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  let inv_slot = rat_checked(wi, tw)
  let scale_slot = rat_checked(tw, wi)
  let next_scale = rat_mul(cur.scale, inv_slot)
  let next_offset = rat_add(
    rat_mul(cur.scale, rat_sub(slo, rat_mul(cr, inv_slot))),
    cur.offset,
  )
  if cur.is_point {
    let pt = rat_add(rat_mul(rat_sub(cur.query.start, slo), scale_slot), cr)
    self.push_from(
      scratch,
      {
        ..cur,
        node: child,
        query: @time.Span(pt, pt),
        scale: next_scale,
        offset: next_offset,
      },
      out,
    )
  } else {
    let ss = @time.Span(slo, shi)
    if span_overlaps(cur.query, ss) {
      let sp_sub = span_clip(cur.query, ss)
      self.push_from(
        scratch,
        {
          ..cur,
          node: child,
          query: @time.Span(
            rat_add(rat_mul(rat_sub(sp_sub.start, slo), scale_slot), cr),
            rat_add(rat_mul(rat_sub(sp_sub.end, slo), scale_slot), cr),
          ),
          scale: next_scale,
          offset: next_offset,
        },
        out,
      )
    }
  }
}

///|
fn TransformVM::push_shifted(
  self : TransformVM,
  scratch : Int32,
  cur : FrameHdr,
  child : Int32,
  clipped : @time.Span,
  shift : @time.Rational,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  let next_offset = rat_sub(cur.offset, rat_mul(cur.scale, shift))
  if cur.is_point {
    let pt = rat_add(cur.query.start, shift)
    self.push_from(
      scratch,
      { ..cur, node: child, query: @time.Span(pt, pt), offset: next_offset, },
      out,
    )
  } else {
    self.push_from(
      scratch,
      {
        ..cur,
        node: child,
        query: span_shift_q(clipped, shift),
        offset: next_offset,
      },
      out,
    )
  }
}

///|
fn TransformVM::run_point_query(
  self : TransformVM,
  prog : VmProgram,
  root : Int32,
  t_local : @time.Rational,
  before : Bool,
  out : VmOutBuf,
  scale~ : @time.Rational = @time.Rational::one(),
  offset~ : @time.Rational = @time.Rational::zero(),
  age_scale~ : @time.Rational = @time.Rational::one(),
  age_offset~ : @time.Rational = @time.Rational::zero(),
) -> Unit raise @pattern.QueryError {
  let saved_sp = self.sp
  guard saved_sp < MAX_VM_FRAMES else {
    out.truncated = true
    return
  }
  self.frames[saved_sp] = FrameHdr::root(
    root,
    @time.Span(t_local, t_local),
    scale~,
    offset~,
    age_scale~,
    age_offset~,
    is_point=true,
    before~,
  )
  self.sp = saved_sp + 1
  self.eval_stack(prog, saved_sp, out)
}

///|
/// Apply a single resolved control value to `row` in outer-to-inner nesting
/// order (`Override`: outermost wins; `Multiply`: product of all layers).
fn apply_resolved_ctrl(
  prog : VmProgram,
  slot : Int32,
  val : Double,
  has_bus : Bool,
  binding : VmBusBinding,
  row : VmEventRow,
) -> Unit {
  let bit = 1U << slot
  if prog.control_keys[slot].nesting() is Multiply {
    if (row.ctrl_mask & bit) != 0U {
      row.ctrl_vals[slot] = row.ctrl_vals[slot] * val
    } else {
      row.ctrl_vals[slot] = val
      row.ctrl_mask = row.ctrl_mask | bit
    }
  } else if (row.ctrl_mask & bit) == 0U {
    row.ctrl_vals[slot] = val
    row.ctrl_mask = row.ctrl_mask | bit
  }
  if has_bus && (row.bus_mask & bit) == 0U {
    row.bus_bindings[slot] = binding
    row.bus_mask = row.bus_mask | bit
  }
}

///|
/// Evaluate one `VmCtrlLayer` at exact time `t` and fold it into `row`.
fn TransformVM::eval_ctrl_layer(
  self : TransformVM,
  prog : VmProgram,
  cl : VmCtrlLayer,
  t : @time.Rational,
  row : VmEventRow,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  if cl.kind == 0 {
    apply_resolved_ctrl(
      prog,
      cl.slot,
      cl.value,
      false,
      VmBusBinding::empty(),
      row,
    )
  } else if cl.kind == 1 {
    let binding : VmBusBinding = if prog.buses[cl.id].shape is Ramp {
      { bus_id: cl.id, scale: cl.age_scale, offset: cl.age_offset, }
    } else {
      { bus_id: cl.id, scale: cl.scale, offset: cl.offset, }
    }
    let val = binding.eval_at(prog, t)
    apply_resolved_ctrl(prog, cl.slot, val, true, binding, row)
  } else {
    let before = cl.scale.is_negative()
    let t_local = rat_div(rat_sub(t, cl.offset), cl.scale)
    self.ctrl_match_count = 0
    self.run_point_query(
      prog,
      cl.id,
      t_local,
      before,
      out,
      scale=cl.scale,
      offset=cl.offset,
      age_scale=cl.age_scale,
      age_offset=cl.age_offset,
    )
    // Within a single ModulateControl layer, simultaneous matches on the same
    // control slot resolve last-wins (matching `merge_control` semantics).
    let mut tree_mask = 0U
    let mut tree_bus_mask = 0U
    for mi in 0..<self.ctrl_match_count {
      let cm = self.ctrl_matches[mi]
      let bit = 1U << cm.slot
      if cm.is_bus {
        let binding : VmBusBinding = if prog.buses[cm.bus_id].shape is Ramp {
          { bus_id: cm.bus_id, scale: cm.age_scale, offset: cm.age_offset, }
        } else {
          { bus_id: cm.bus_id, scale: cm.scale, offset: cm.offset, }
        }
        self.tree_vals[cm.slot] = binding.eval_at(prog, t)
        self.tree_bus_bindings[cm.slot] = binding
        tree_mask = tree_mask | bit
        tree_bus_mask = tree_bus_mask | bit
      } else {
        self.tree_vals[cm.slot] = cm.val
        tree_mask = tree_mask | bit
        tree_bus_mask = tree_bus_mask & bit.lnot()
      }
    }
    let mut tm = tree_mask
    let mut s = 0
    while tm != 0U {
      if (tm & 1U) != 0U {
        let bit = 1U << s
        let has_bus = (tree_bus_mask & bit) != 0U
        apply_resolved_ctrl(
          prog,
          s,
          self.tree_vals[s],
          has_bus,
          self.tree_bus_bindings[s],
          row,
        )
      }
      tm = tm >> 1
      s += 1
    }
  }
}

///|
fn TransformVM::resolve_voice_layers(
  self : TransformVM,
  prog : VmProgram,
  voice_slot : Int32,
  voice_len : Int32,
  w_out : @time.Span,
  total_ply : Int32,
  kk : Int32,
  fallback_sid : Int32,
  out : VmOutBuf,
) -> Int32 raise @pattern.QueryError {
  let cur_v = voice_slot * MAX_VM_VOICE_LAYERS
  for vi in 0..<voice_len {
    let vl = self.voices[cur_v + vi]
    let span = ply_sub_span(w_out, total_ply, kk, vl.outer_ply)
    let t_edge = if vl.scale.is_negative() { span.end } else { span.start }
    let t_local = rat_div(rat_sub(t_edge, vl.offset), vl.scale)
    self.resolved_voice = -1
    self.run_point_query(prog, vl.root, t_local, false, out)
    if self.resolved_voice >= 0 {
      return self.resolved_voice
    }
  }
  fallback_sid
}

///|
fn TransformVM::emit_leaf(
  self : TransformVM,
  prog : VmProgram,
  f : FrameHdr,
  sound_idx : Int32,
  pitch : Double,
  atom_idx : Int32,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  let reversed = f.scale.is_negative()
  let scratch = MAX_VM_FRAMES
  let cur_c = scratch * MAX_VM_CTRL_LAYERS
  let cur_r = scratch * MAX_VM_REFS

  let lo_c = f.query.start.floor()
  let hi_c = f.query.end.floor()
  for c in lo_c..<=hi_c {
    let w_local = @time.Span(
      @time.Rational::from_int64(c),
      @time.Rational::from_int64(c + 1L),
    )
    guard span_overlaps(f.query, w_local) else { continue }
    let p_local = span_clip(f.query, w_local)
    let w_out = f.map_span(w_local)
    let p_out = f.map_span(p_local)
    let n = f.ply
    let step = rat_div(
      rat_sub(w_out.end, w_out.start),
      @time.Rational::from_int(n),
    )
    for k in 0..<n {
      let kk = if f.ply_rev { n - 1 - k } else { k }
      let sub_lo = rat_add(
        w_out.start,
        rat_mul(step, @time.Rational::from_int(kk)),
      )
      let sub_w = @time.Span(sub_lo, rat_add(sub_lo, step))
      guard span_overlaps(sub_w, p_out) else { continue }
      guard self.degrades_survive_ply(scratch, f.degrade_len, w_out, n, kk) else {
        continue
      }
      let part = span_clip(sub_w, p_out)
      let final_sid = if f.voice_len > 0 {
        self.resolve_voice_layers(
          prog,
          scratch,
          f.voice_len,
          w_out,
          n,
          kk,
          sound_idx,
          out,
        )
      } else {
        sound_idx
      }
      guard out.count < out.rows.length() else {
        out.truncated = true
        return
      }
      let row = out.rows[out.count]
      row.whole = sub_w
      row.part = part
      row.sound_idx = final_sid
      row.pitch = pitch
      row.ctrl_mask = 0U
      row.bus_mask = 0U
      for ci in 0..<f.ctrl_len {
        self.eval_ctrl_layer(
          prog,
          self.ctrl_ops[cur_c + ci],
          part.start,
          row,
          out,
        )
      }
      row.reversed = reversed
      row.atom_idx = atom_idx
      row.ref_len = f.ref_len
      for ri in 0..<f.ref_len {
        row.refs[ri] = self.ref_ids[cur_r + ri]
      }
      out.count += 1
    }
  }
}

///|
fn TransformVM::emit_slice_leaf(
  self : TransformVM,
  prog : VmProgram,
  f : FrameHdr,
  slice_begin : Double,
  slice_end : Double,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  guard f.slice_body >= 0 else { return }
  let reversed = f.scale.is_negative()
  let scratch = MAX_VM_FRAMES
  let cur_c = scratch * MAX_VM_CTRL_LAYERS
  let cur_r = scratch * MAX_VM_REFS
  let begin_slot = f.slice_begin_slot
  let end_slot = f.slice_end_slot
  let lo_c = f.query.start.floor()
  let hi_c = f.query.end.floor()
  for c in lo_c..<=hi_c {
    let w_local = @time.Span(
      @time.Rational::from_int64(c),
      @time.Rational::from_int64(c + 1L),
    )
    guard span_overlaps(f.query, w_local) else { continue }
    let p_local = span_clip(f.query, w_local)
    let w_out = f.map_span(w_local)
    let p_out = f.map_span(p_local)
    let n = f.ply
    let step = rat_div(
      rat_sub(w_out.end, w_out.start),
      @time.Rational::from_int(n),
    )
    for k in 0..<n {
      let kk = if f.ply_rev { n - 1 - k } else { k }
      let sub_lo = rat_add(
        w_out.start,
        rat_mul(step, @time.Rational::from_int(kk)),
      )
      let sub_w = @time.Span(sub_lo, rat_add(sub_lo, step))
      guard span_overlaps(sub_w, p_out) else { continue }
      guard self.degrades_survive_ply(scratch, f.degrade_len, w_out, n, kk) else {
        continue
      }
      let part = span_clip(sub_w, p_out)
      let t_edge = if f.slice_scale.is_negative() {
        sub_w.end
      } else {
        sub_w.start
      }
      let t_local = rat_div(rat_sub(t_edge, f.slice_offset), f.slice_scale)
      // Resolve slice body with outer affine coordinates inherited so signals
      // and control patterns inside `body` track outer time transforms.
      self.body_match_count = 0
      self.run_point_query(
        prog,
        f.slice_body,
        t_local,
        false,
        out,
        scale=f.slice_scale,
        offset=f.slice_offset,
        age_scale=f.slice_age_scale,
        age_offset=f.slice_age_offset,
      )
      guard self.body_match_count > 0 else { continue }
      let outer_voice = if f.voice_len > 0 {
        self.resolve_voice_layers(
          prog,
          scratch,
          f.voice_len,
          w_out,
          n,
          kk,
          -1,
          out,
        )
      } else {
        -1
      }
      for mi in 0..<self.body_match_count {
        guard out.count < out.rows.length() else {
          out.truncated = true
          break
        }
        let bm = self.body_matches[mi]
        let bm_c = mi * MAX_VM_CTRL_LAYERS
        let bm_r = mi * MAX_VM_REFS
        let row = out.rows[out.count]
        row.whole = sub_w
        row.part = part
        row.sound_idx = if outer_voice >= 0 {
          outer_voice
        } else {
          bm.sound_idx
        }
        row.pitch = bm.pitch
        row.reversed = reversed
        row.atom_idx = bm.atom_idx
        row.ctrl_mask = 0U
        row.bus_mask = 0U
        // Evaluate outer controls -> Slice Begin/End -> inner body controls
        // in exact outer-to-inner nesting order at `part.start`.
        for ci in 0..<f.ctrl_len {
          self.eval_ctrl_layer(
            prog,
            self.ctrl_ops[cur_c + ci],
            part.start,
            row,
            out,
          )
        }
        if begin_slot >= 0 {
          apply_resolved_ctrl(
            prog,
            begin_slot,
            slice_begin,
            false,
            VmBusBinding::empty(),
            row,
          )
        }
        if end_slot >= 0 {
          apply_resolved_ctrl(
            prog,
            end_slot,
            slice_end,
            false,
            VmBusBinding::empty(),
            row,
          )
        }
        for ci in 0..<bm.ctrl_len {
          self.eval_ctrl_layer(
            prog,
            self.body_ctrl_ops[bm_c + ci],
            part.start,
            row,
            out,
          )
        }
        let mut rlen = 0
        for ri in 0..<f.ref_len {
          if rlen < MAX_VM_REFS {
            row.refs[rlen] = self.ref_ids[cur_r + ri]
            rlen += 1
          }
        }
        for ri in 0..<bm.ref_len {
          if rlen < MAX_VM_REFS {
            row.refs[rlen] = self.body_ref_ids[bm_r + ri]
            rlen += 1
          }
        }
        row.ref_len = rlen
        out.count += 1
      }
    }
  }
}

///|
/// Single unified stack-VM interpreter for interval queries (`!is_point`)
/// and point-lookups (`is_point`: `Instruments`, discrete `ModulateControl`,
/// and `Slice` body/index lookup). Runs until `self.sp == sp_base`.
fn TransformVM::eval_stack(
  self : TransformVM,
  prog : VmProgram,
  sp_base : Int32,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  while self.sp > sp_base {
    let top = self.sp - 1
    let cur = self.frames[top]
    if !cur.is_point && cur.query.is_empty() {
      self.sp = top
      continue
    }
    // Single-child environment transforms update the top frame in place
    // with zero `copy_env` round-trips.
    match prog.ops[cur.node] {
      OpScale(child, f) => {
        let inv = rat_div(@time.Rational::one(), f)
        self.frames[top] = {
          ..cur,
          node: child,
          query: @time.Span(
            rat_mul(cur.query.start, f),
            rat_mul(cur.query.end, f),
          ),
          scale: rat_mul(cur.scale, inv),
          age_scale: rat_mul(cur.age_scale, inv),
        }
        continue
      }
      OpPly(child, n) => {
        self.frames[top] = {
          ..cur,
          node: child,
          ply: if cur.is_point {
            cur.ply
          } else {
            cur.ply * n
          },
          ply_rev: if cur.is_point {
            cur.ply_rev
          } else if cur.ply == 1 {
            cur.scale.is_negative()
          } else {
            cur.ply_rev
          },
        }
        continue
      }
      OpDegrade(child, seed, threshold) => {
        self.degrades[top * MAX_VM_DEGRADES + cur.degrade_len] = {
          seed,
          threshold,
          scale: cur.scale,
          offset: cur.offset,
          outer_ply: cur.ply,
        }
        self.frames[top] = {
          ..cur,
          node: child,
          degrade_len: cur.degrade_len + 1,
        }
        continue
      }
      OpInstruments(child, voice_root) => {
        self.voices[top * MAX_VM_VOICE_LAYERS + cur.voice_len] = {
          root: voice_root,
          scale: cur.scale,
          offset: cur.offset,
          outer_ply: cur.ply,
        }
        self.frames[top] = { ..cur, node: child, voice_len: cur.voice_len + 1, }
        continue
      }
      OpRef(child, ref_id) => {
        self.ref_ids[top * MAX_VM_REFS + cur.ref_len] = ref_id
        self.frames[top] = { ..cur, node: child, ref_len: cur.ref_len + 1, }
        continue
      }
      OpSetCtrl(child, slot, v) => {
        self.ctrl_ops[top * MAX_VM_CTRL_LAYERS + cur.ctrl_len] = VmCtrlLayer::static_val(
          slot, v,
        )
        self.frames[top] = { ..cur, node: child, ctrl_len: cur.ctrl_len + 1, }
        continue
      }
      OpFollow(child, slot, bus_id) => {
        self.ctrl_ops[top * MAX_VM_CTRL_LAYERS + cur.ctrl_len] = {
          kind: 1,
          slot,
          id: bus_id,
          value: 0.0,
          scale: cur.scale,
          offset: cur.offset,
          age_scale: cur.age_scale,
          age_offset: cur.age_offset,
        }
        self.frames[top] = { ..cur, node: child, ctrl_len: cur.ctrl_len + 1, }
        continue
      }
      OpModCtrl(child, ctrl_root) => {
        self.ctrl_ops[top * MAX_VM_CTRL_LAYERS + cur.ctrl_len] = {
          kind: 2,
          slot: -1,
          id: ctrl_root,
          value: 0.0,
          scale: cur.scale,
          offset: cur.offset,
          age_scale: cur.age_scale,
          age_offset: cur.age_offset,
        }
        self.frames[top] = { ..cur, node: child, ctrl_len: cur.ctrl_len + 1, }
        continue
      }
      _ => ()
    }
    self.sp = top
    let scratch = if cur.is_point { MAX_VM_FRAMES + 1 } else { MAX_VM_FRAMES }
    self.copy_env(scratch, top, cur)
    match prog.ops[cur.node] {
      OpSilence => ()
      OpPlay(sid, pitch, atom_idx) =>
        if !cur.is_point {
          self.emit_leaf(prog, cur, sid, pitch, atom_idx, out)
        } else if self.point_survives_degrades(scratch, cur) {
          guard self.body_match_count < MAX_VM_POINT_MATCHES else {
            out.truncated = true
            continue
          }
          let own_slot = self.sp
          let mut final_sid = sid
          if cur.voice_len > 0 {
            let c = cycle_of_point(cur.query.start, cur.before)
            let w_out = cur.map_span(
              @time.Span(
                @time.Rational::from_int64(c),
                @time.Rational::from_int64(c + 1L),
              ),
            )
            self.sp = own_slot + 1
            final_sid = self.resolve_voice_layers(
              prog,
              own_slot,
              cur.voice_len,
              w_out,
              1,
              0,
              sid,
              out,
            )
            self.sp = own_slot
          }
          let src_c = own_slot * MAX_VM_CTRL_LAYERS
          let src_r = own_slot * MAX_VM_REFS
          let mi = self.body_match_count
          self.body_matches[mi] = {
            sound_idx: final_sid,
            pitch,
            atom_idx,
            ctrl_len: cur.ctrl_len,
            ref_len: cur.ref_len,
          }
          let dst_c = mi * MAX_VM_CTRL_LAYERS
          for ci in 0..<cur.ctrl_len {
            self.body_ctrl_ops[dst_c + ci] = self.ctrl_ops[src_c + ci]
          }
          let dst_r = mi * MAX_VM_REFS
          for ri in 0..<cur.ref_len {
            self.body_ref_ids[dst_r + ri] = self.ref_ids[src_r + ri]
          }
          self.body_match_count = mi + 1
        }
      OpVoice(vid) =>
        if cur.is_point && self.point_survives_degrades(scratch, cur) {
          self.resolved_voice = vid
        }
      OpCtrlVal(slot, val) =>
        if cur.is_point && self.point_survives_degrades(scratch, cur) {
          if self.ctrl_match_count < MAX_VM_POINT_MATCHES {
            self.ctrl_matches[self.ctrl_match_count] = {
              slot,
              is_bus: false,
              val,
              bus_id: -1,
              scale: cur.scale,
              offset: cur.offset,
              age_scale: cur.age_scale,
              age_offset: cur.age_offset,
            }
            self.ctrl_match_count += 1
          } else {
            out.truncated = true
          }
        }
      OpCtrlBus(slot, bus_id) =>
        if cur.is_point && self.point_survives_degrades(scratch, cur) {
          if self.ctrl_match_count < MAX_VM_POINT_MATCHES {
            self.ctrl_matches[self.ctrl_match_count] = {
              slot,
              is_bus: true,
              val: 0.0,
              bus_id,
              scale: cur.scale,
              offset: cur.offset,
              age_scale: cur.age_scale,
              age_offset: cur.age_offset,
            }
            self.ctrl_match_count += 1
          } else {
            out.truncated = true
          }
        }
      OpSliceIdx(begin, end) =>
        if cur.is_point {
          if self.point_survives_degrades(scratch, cur) {
            self.slice_idx_hits += 1
          }
        } else {
          self.emit_slice_leaf(prog, cur, begin, end, out)
        }
      OpStack(s, len) => {
        let mut i = len - 1
        while i >= 0 {
          self.push_from(scratch, { ..cur, node: prog.children[s + i], }, out)
          i -= 1
        }
      }
      OpWeighted(s, len, total_w) => {
        guard len > 0 && total_w > 0 else { continue }
        let tw = total_w.to_int64()
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let cr = @time.Rational::from_int64(c)
          let pos = rat_mul(
            rat_sub(cur.query.start, cr),
            @time.Rational::from_int64(tw),
          )
          let mut cum = 0L
          for i in 0..<len {
            let wi = prog.weights[s + i].to_int64()
            let next_cum = cum + wi
            let cum_r = @time.Rational::from_int64(cum)
            let next_r = @time.Rational::from_int64(next_cum)
            let in_slot = if cur.before {
              pos > cum_r && pos <= next_r
            } else {
              pos >= cum_r && pos < next_r
            }
            if in_slot {
              self.push_subslot(
                scratch,
                cur,
                prog.children[s + i],
                cr,
                rat_add(cr, rat_checked(cum, tw)),
                rat_add(cr, rat_checked(next_cum, tw)),
                wi,
                tw,
                out,
              )
              break
            }
            cum = next_cum
          }
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cr = @time.Rational::from_int64(c)
          let cp = span_clip(
            cur.query,
            @time.Span(cr, @time.Rational::from_int64(c + 1L)),
          )
          let mut cum_end = tw
          let mut i = len - 1
          while i >= 0 {
            let wi = prog.weights[s + i].to_int64()
            let cum_start = cum_end - wi
            self.push_subslot(
              scratch,
              { ..cur, query: cp, },
              prog.children[s + i],
              cr,
              rat_add(cr, rat_checked(cum_start, tw)),
              rat_add(cr, rat_checked(cum_end, tw)),
              wi,
              tw,
              out,
            )
            cum_end = cum_start
            i -= 1
          }
        }
      }
      OpRev(child) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let anchor = @time.Rational::from_int64(2L * c + 1L)
          let pt = rat_sub(anchor, cur.query.start)
          self.push_from(
            scratch,
            {
              ..cur,
              node: child,
              query: @time.Span(pt, pt),
              scale: rat_neg(cur.scale),
              offset: rat_add(rat_mul(cur.scale, anchor), cur.offset),
              before: !cur.before,
            },
            out,
          )
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          let anchor = @time.Rational::from_int64(2L * c + 1L)
          self.push_from(
            scratch,
            {
              ..cur,
              node: child,
              query: @time.Span(
                rat_sub(anchor, cp.end),
                rat_sub(anchor, cp.start),
              ),
              scale: rat_neg(cur.scale),
              offset: rat_add(rat_mul(cur.scale, anchor), cur.offset),
            },
            out,
          )
        }
      OpIter(child, n) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let rot = @clock_grid.rotation(c, n)
          let shift = rat_checked(rot, n)
          self.push_shifted(scratch, cur, child, cur.query, shift, out)
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          let rot = @clock_grid.rotation(c, n)
          let shift = rat_checked(rot, n)
          self.push_shifted(scratch, cur, child, cp, shift, out)
        }
      OpLoopCycle(child, start, cycles) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let off = @clock_grid.loop_offset(c, start, cycles)
          let shift = @time.Rational::from_int64(off)
          self.push_shifted(scratch, cur, child, cur.query, shift, out)
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          let off = @clock_grid.loop_offset(c, start, cycles)
          let shift = @time.Rational::from_int64(off)
          self.push_shifted(scratch, cur, child, cp, shift, out)
        }
      OpScramble(child, slots, threshold, seed) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let cr = @time.Rational::from_int64(c)
          let scaled = rat_mul(
            rat_sub(cur.query.start, cr),
            @time.Rational::from_int64(slots),
          )
          let mut k = if cur.before && scaled.is_integer() {
            scaled.numerator - 1L
          } else {
            scaled.floor()
          }
          if k < 0L {
            k = 0L
          } else if k >= slots {
            k = slots - 1L
          }
          let base = k * 2L
          let off = @clock_grid.scramble_offset(
            slot=k,
            slots~,
            threshold~,
            jump_draw=@random.draw_pair_u53(seed~, first=c, second=base),
            target_draw=@random.draw_pair_u53(seed~, first=c, second=base + 1L),
          )
          let shift = rat_checked(off, slots)
          self.push_shifted(scratch, cur, child, cur.query, shift, out)
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cr = @time.Rational::from_int64(c)
          let cp = span_clip(
            cur.query,
            @time.Span(cr, @time.Rational::from_int64(c + 1L)),
          )
          let mut k = slots - 1L
          while k >= 0L {
            let slo = rat_add(cr, rat_checked(k, slots))
            let shi = rat_add(cr, rat_checked(k + 1L, slots))
            let ss = @time.Span(slo, shi)
            if span_overlaps(cp, ss) {
              let sp_sub = span_clip(cp, ss)
              let base = k * 2L
              let off = @clock_grid.scramble_offset(
                slot=k,
                slots~,
                threshold~,
                jump_draw=@random.draw_pair_u53(seed~, first=c, second=base),
                target_draw=@random.draw_pair_u53(
                  seed~,
                  first=c,
                  second=base + 1L,
                ),
              )
              let shift = rat_checked(off, slots)
              self.push_shifted(scratch, cur, child, sp_sub, shift, out)
            }
            k -= 1L
          }
        }
      OpEvery(a, b, n) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          self.push_from(
            scratch,
            {
              ..cur,
              node: if @clock_grid.rotation(c, n) == 0L {
                b
              } else {
                a
              },
            },
            out,
          )
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          self.push_from(
            scratch,
            {
              ..cur,
              node: if @clock_grid.rotation(c, n) == 0L {
                b
              } else {
                a
              },
              query: cp,
            },
            out,
          )
        }
      OpEuclid(child, r) => {
        let steps = r.steps()
        let n64 = steps.to_int64()
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let cr = @time.Rational::from_int64(c)
          let scaled = rat_mul(
            rat_sub(cur.query.start, cr),
            @time.Rational::from_int64(n64),
          )
          let mut idx = if cur.before && scaled.is_integer() {
            scaled.numerator.to_int() - 1
          } else {
            scaled.floor().to_int()
          }
          if idx < 0 {
            idx = 0
          } else if idx >= steps {
            idx = steps - 1
          }
          if r[idx] {
            self.push_subslot(
              scratch,
              cur,
              child,
              cr,
              rat_add(cr, rat_checked(idx.to_int64(), n64)),
              rat_add(cr, rat_checked(idx.to_int64() + 1L, n64)),
              1L,
              n64,
              out,
            )
          }
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(scratch, cur, c + 1L, out)
          let cr = @time.Rational::from_int64(c)
          let cp = span_clip(
            cur.query,
            @time.Span(cr, @time.Rational::from_int64(c + 1L)),
          )
          let mut i = steps - 1
          while i >= 0 {
            if r[i] {
              self.push_subslot(
                scratch,
                { ..cur, query: cp, },
                child,
                cr,
                rat_add(cr, rat_checked(i.to_int64(), n64)),
                rat_add(cr, rat_checked(i.to_int64() + 1L, n64)),
                1L,
                n64,
                out,
              )
            }
            i -= 1
          }
        }
      }
      OpSlice(body, idx_root, begin_slot, end_slot) =>
        if cur.is_point {
          // Count active hits in the inner slice's index driver; duplicate the
          // resolved `body` matches for each simultaneous inner index hit.
          let own_slot = self.sp
          self.sp = own_slot + 1
          self.slice_idx_hits = 0
          self.run_point_query(prog, idx_root, cur.query.start, cur.before, out)
          let hits = self.slice_idx_hits
          if hits > 0 {
            let start_bm = self.body_match_count
            self.frames[own_slot] = { ..cur, node: body, }
            self.sp = own_slot + 1
            self.eval_stack(prog, own_slot, out)
            let added = self.body_match_count - start_bm
            if hits > 1 && added > 0 {
              for _ in 1..<hits {
                for j in 0..<added {
                  guard self.body_match_count < MAX_VM_POINT_MATCHES else {
                    out.truncated = true
                    break
                  }
                  let src = start_bm + j
                  let dst = self.body_match_count
                  let bm = self.body_matches[src]
                  self.body_matches[dst] = bm
                  let src_c = src * MAX_VM_CTRL_LAYERS
                  let dst_c = dst * MAX_VM_CTRL_LAYERS
                  for ci in 0..<bm.ctrl_len {
                    self.body_ctrl_ops[dst_c + ci] = self.body_ctrl_ops[src_c +
                      ci]
                  }
                  let src_r = src * MAX_VM_REFS
                  let dst_r = dst * MAX_VM_REFS
                  for ri in 0..<bm.ref_len {
                    self.body_ref_ids[dst_r + ri] = self.body_ref_ids[src_r + ri]
                  }
                  self.body_match_count = dst + 1
                }
              }
            }
          }
          self.sp = own_slot
        } else {
          self.push_from(
            scratch,
            {
              ..cur,
              node: idx_root,
              slice_body: body,
              slice_scale: cur.scale,
              slice_offset: cur.offset,
              slice_age_scale: cur.age_scale,
              slice_age_offset: cur.age_offset,
              slice_begin_slot: begin_slot,
              slice_end_slot: end_slot,
            },
            out,
          )
        }
      OpScale(_, _)
      | OpPly(_, _)
      | OpDegrade(_, _, _)
      | OpInstruments(_, _)
      | OpRef(_, _)
      | OpSetCtrl(_, _, _)
      | OpFollow(_, _, _)
      | OpModCtrl(_, _) => ()
    }
  }
}

///|
/// Hot-path query into a pre-allocated `VmOutBuf`: zero recursion, zero
/// bottom-up rewrites, and zero Native C heap allocations.
#internal(score_compilation)
pub fn TransformVM::query(
  self : TransformVM,
  prog : VmProgram,
  span : @time.Span,
  out : VmOutBuf,
) -> Int32 raise @pattern.QueryError {
  out.count = 0
  out.truncated = false
  self.sp = 0
  guard !span.is_empty() else { return 0 }
  let one = @time.Rational::one()
  match prog.mode {
    VmLoop(root) => {
      self.frames[0] = FrameHdr::root(root, span)
      self.sp = 1
      self.eval_stack(prog, 0, out)
    }
    VmSong(sections, total, repeat) => {
      guard total.is_positive() else { return 0 }
      let first_k = if repeat { rat_div(span.start, total).floor() } else { 0L }
      let last_k = if repeat { rat_div(span.end, total).floor() } else { 0L }
      for k in first_k..<=last_k {
        let shift = rat_mul(@time.Rational::from_int64(k), total)
        let p_span = @time.Span(shift, rat_add(shift, total))
        guard span_overlaps(span, p_span) else { continue }
        let clipped = span_clip(span, p_span)
        for i in 0..<sections.length() {
          let sec = sections[i]
          let sec_start = rat_add(sec.start, shift)
          let sec_end = rat_add(sec.end, shift)
          let sec_span = @time.Span(sec_start, sec_end)
          guard span_overlaps(clipped, sec_span) else { continue }
          let sub = span_clip(clipped, sec_span)
          let local_start = rat_mul(rat_sub(sub.start, sec_start), sec.rate)
          let local_end = rat_mul(rat_sub(sub.end, sec_start), sec.rate)
          let inv_rate = rat_div(one, sec.rate)
          self.frames[0] = FrameHdr::root(
            sec.root,
            @time.Span(local_start, local_end),
            scale=inv_rate,
            offset=sec_start,
            age_scale=inv_rate,
            age_offset=sec_start,
          )
          self.sp = 1
          self.eval_stack(prog, 0, out)
        }
      }
    }
  }
  out.count
}

///|
/// Convenience query returning materialized `VmEvent`s, automatically growing
/// the output buffer if `capacity` is exceeded.
#internal(score_compilation)
pub fn TransformVM::query_events(
  self : TransformVM,
  prog : VmProgram,
  span : @time.Span,
  capacity~ : Int32 = 256,
) -> Array[VmEvent] raise @pattern.QueryError {
  let mut cap = if capacity > 0 { capacity } else { 1 }
  let max_cap = 65536
  for ;; {
    let buf = VmOutBuf(capacity=cap)
    let n = self.query(prog, span, buf)
    if !buf.is_truncated() || buf.len() < buf.capacity() || cap >= max_cap {
      return Array::makei(n, i => buf.rows[i].to_event(prog))
    }
    cap = if cap * 2 <= max_cap { cap * 2 } else { max_cap }
  }
}

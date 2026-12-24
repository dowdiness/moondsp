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
fn TransformVM::degrades_survive(
  self : TransformVM,
  slot : Int32,
  degrade_len : Int32,
  out_whole : @time.Span,
) -> Bool raise @pattern.QueryError {
  let base = slot * MAX_VM_DEGRADES
  for d in 0..<degrade_len {
    if !self.degrades[base + d].survives(out_whole) {
      return false
    }
  }
  true
}

///|
fn TransformVM::copy_env(
  self : TransformVM,
  dst_slot : Int32,
  src_slot : Int32,
  hdr : FrameHdr,
) -> Unit {
  if hdr.ctrl_mask != 0U {
    let dst_c = dst_slot * MAX_VM_CONTROLS
    let src_c = src_slot * MAX_VM_CONTROLS
    let mut m = hdr.ctrl_mask
    let mut s = 0
    while m != 0U {
      if (m & 1U) != 0U {
        self.ctrl_vals[dst_c + s] = self.ctrl_vals[src_c + s]
      }
      m = m >> 1
      s += 1
    }
  }
  if hdr.bus_mask != 0U {
    let dst_c = dst_slot * MAX_VM_CONTROLS
    let src_c = src_slot * MAX_VM_CONTROLS
    let mut bm = hdr.bus_mask
    let mut bs = 0
    while bm != 0U {
      if (bm & 1U) != 0U {
        self.bus_bindings[dst_c + bs] = self.bus_bindings[src_c + bs]
      }
      bm = bm >> 1
      bs += 1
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
  if hdr.ctrl_layer_len > 0 {
    let dst_l = dst_slot * MAX_VM_CTRL_LAYERS
    let src_l = src_slot * MAX_VM_CTRL_LAYERS
    for i in 0..<hdr.ctrl_layer_len {
      self.ctrl_layers[dst_l + i] = self.ctrl_layers[src_l + i]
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
fn TransformVM::write_row(
  self : TransformVM,
  f : FrameHdr,
  ref_slot : Int32,
  ctrl_slot : Int32,
  sub_w : @time.Span,
  part : @time.Span,
  sound_idx : Int32,
  pitch : Double,
  atom_idx : Int32,
  reversed : Bool,
  ctrl_mask : UInt32,
  bus_mask : UInt32,
  out : VmOutBuf,
) -> Unit {
  guard out.count < out.rows.length() else {
    out.truncated = true
    return
  }
  let cur_c = ctrl_slot * MAX_VM_CONTROLS
  let cur_r = ref_slot * MAX_VM_REFS
  let row = out.rows[out.count]
  row.whole = sub_w
  row.part = part
  row.sound_idx = sound_idx
  row.pitch = pitch
  row.ctrl_mask = ctrl_mask
  let mut m = ctrl_mask
  let mut s = 0
  while m != 0U {
    if (m & 1U) != 0U {
      row.ctrl_vals[s] = self.ctrl_vals[cur_c + s]
    }
    m = m >> 1
    s += 1
  }
  row.bus_mask = bus_mask
  let mut bm = bus_mask
  let mut bs = 0
  while bm != 0U {
    if (bm & 1U) != 0U {
      row.bus_bindings[bs] = self.bus_bindings[cur_c + bs]
    }
    bm = bm >> 1
    bs += 1
  }
  row.reversed = reversed
  row.atom_idx = atom_idx
  row.ref_len = f.ref_len
  for i in 0..<f.ref_len {
    row.refs[i] = self.ref_ids[cur_r + i]
  }
  out.count += 1
}

///|
fn TransformVM::run_point_query(
  self : TransformVM,
  prog : VmProgram,
  root : Int32,
  t_local : @time.Rational,
  before : Bool,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  let saved_sp = self.sp
  guard saved_sp < MAX_VM_FRAMES else {
    out.truncated = true
    return
  }
  let one = @time.Rational::one()
  let zero = @time.Rational::zero()
  self.frames[saved_sp] = {
    node: root,
    query: @time.Span(t_local, t_local),
    scale: one,
    offset: zero,
    age_scale: one,
    age_offset: zero,
    ply: 1,
    ctrl_mask: 0U,
    bus_mask: 0U,
    ref_len: 0,
    degrade_len: 0,
    voice_len: 0,
    ctrl_layer_len: 0,
    slice_body: -1,
    slice_scale: one,
    slice_offset: zero,
    slice_begin_slot: -1,
    slice_end_slot: -1,
    is_point: true,
    before,
  }
  self.sp = saved_sp + 1
  self.eval_stack(prog, saved_sp, out)
}

///|
#valtype
priv struct ResolvedMasks {
  ctrl_mask : UInt32
  bus_mask : UInt32
}

///|
fn TransformVM::resolve_ctrl_layers(
  self : TransformVM,
  prog : VmProgram,
  f : FrameHdr,
  src_slot : Int32,
  dst_slot : Int32,
  sub_w : @time.Span,
  out : VmOutBuf,
) -> ResolvedMasks raise @pattern.QueryError {
  let mut ctrl_mask = f.ctrl_mask
  let mut bus_mask = f.bus_mask
  // Copy base controls and buses into dst_slot so src_slot stays immutable
  // across multi-cycle / ply iterations.
  let src_c = src_slot * MAX_VM_CONTROLS
  let dst_c = dst_slot * MAX_VM_CONTROLS
  let mut m = ctrl_mask
  let mut s = 0
  while m != 0U {
    if (m & 1U) != 0U {
      self.ctrl_vals[dst_c + s] = self.ctrl_vals[src_c + s]
    }
    m = m >> 1
    s += 1
  }
  let mut bm = bus_mask
  let mut bs = 0
  while bm != 0U {
    if (bm & 1U) != 0U {
      self.bus_bindings[dst_c + bs] = self.bus_bindings[src_c + bs]
    }
    bm = bm >> 1
    bs += 1
  }
  let cur_l = src_slot * MAX_VM_CTRL_LAYERS
  // Evaluate layers outer-to-inner; outer controls win on Override and
  // multiply on Multiply (matching `merge_control` nesting semantics).
  for li in 0..<f.ctrl_layer_len {
    let cl = self.ctrl_layers[cur_l + li]
    let t_edge = if cl.scale.is_negative() { sub_w.end } else { sub_w.start }
    let t_local = rat_div(rat_sub(t_edge, cl.offset), cl.scale)
    self.ctrl_match_count = 0
    self.run_point_query(prog, cl.root, t_local, false, out)
    for mi in 0..<self.ctrl_match_count {
      let cm = self.ctrl_matches[mi]
      let bit = 1U << cm.slot
      if cm.is_bus {
        let is_mul = prog.control_keys[cm.slot].nesting() is Multiply
        let blocked = if is_mul {
          (bus_mask & bit) != 0U
        } else {
          ((ctrl_mask | bus_mask) & bit) != 0U
        }
        if !blocked {
          self.bus_bindings[dst_c + cm.slot] = if prog.buses[cm.bus_id].shape
            is Ramp {
            { bus_id: cm.bus_id, scale: cl.age_scale, offset: cl.age_offset, }
          } else {
            { bus_id: cm.bus_id, scale: cl.scale, offset: cl.offset, }
          }
          bus_mask = bus_mask | bit
        }
      } else if cm.is_mul {
        if (ctrl_mask & bit) != 0U {
          self.ctrl_vals[dst_c + cm.slot] = self.ctrl_vals[dst_c + cm.slot] *
            cm.val
        } else {
          self.ctrl_vals[dst_c + cm.slot] = cm.val
          ctrl_mask = ctrl_mask | bit
        }
      } else if ((ctrl_mask | bus_mask) & bit) == 0U {
        self.ctrl_vals[dst_c + cm.slot] = cm.val
        ctrl_mask = ctrl_mask | bit
      }
    }
  }
  { ctrl_mask, bus_mask, }
}

///|
fn TransformVM::resolve_voice_layers(
  self : TransformVM,
  prog : VmProgram,
  voice_slot : Int32,
  voice_len : Int32,
  sub_w : @time.Span,
  fallback_sid : Int32,
  out : VmOutBuf,
) -> Int32 raise @pattern.QueryError {
  let cur_v = voice_slot * MAX_VM_VOICE_LAYERS
  for vi in 0..<voice_len {
    let vl = self.voices[cur_v + vi]
    let t_edge = if vl.scale.is_negative() { sub_w.end } else { sub_w.start }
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
  let leaf_ctrl_scratch = MAX_VM_FRAMES + 2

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
      let kk = if reversed { n - 1 - k } else { k }
      let sub_lo = rat_add(
        w_out.start,
        rat_mul(step, @time.Rational::from_int(kk)),
      )
      let sub_w = @time.Span(sub_lo, rat_add(sub_lo, step))
      guard span_overlaps(sub_w, p_out) else { continue }
      guard self.degrades_survive(scratch, f.degrade_len, sub_w) else {
        continue
      }
      let part = span_clip(sub_w, p_out)
      let mut ctrl_slot = scratch
      let mut final_ctrl = f.ctrl_mask
      let mut final_bus = f.bus_mask
      if f.ctrl_layer_len > 0 {
        let masks = self.resolve_ctrl_layers(
          prog, f, scratch, leaf_ctrl_scratch, sub_w, out,
        )
        ctrl_slot = leaf_ctrl_scratch
        final_ctrl = masks.ctrl_mask
        final_bus = masks.bus_mask
      }
      let final_sid = if f.voice_len > 0 {
        self.resolve_voice_layers(
          prog,
          scratch,
          f.voice_len,
          sub_w,
          sound_idx,
          out,
        )
      } else {
        sound_idx
      }
      self.write_row(
        f, scratch, ctrl_slot, sub_w, part, final_sid, pitch, atom_idx, reversed,
        final_ctrl, final_bus, out,
      )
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
  let leaf_ctrl_scratch = MAX_VM_FRAMES + 2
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
      let kk = if reversed { n - 1 - k } else { k }
      let sub_lo = rat_add(
        w_out.start,
        rat_mul(step, @time.Rational::from_int(kk)),
      )
      let sub_w = @time.Span(sub_lo, rat_add(sub_lo, step))
      guard span_overlaps(sub_w, p_out) else { continue }
      guard self.degrades_survive(scratch, f.degrade_len, sub_w) else {
        continue
      }
      let part = span_clip(sub_w, p_out)
      let t_edge = if f.slice_scale.is_negative() {
        sub_w.end
      } else {
        sub_w.start
      }
      let t_local = rat_div(rat_sub(t_edge, f.slice_offset), f.slice_scale)
      // 1. Resolve slice body first so inner voice/ctrl queries do not clobber
      //    outer voice/ctrl scratch buffers.
      self.body_match_count = 0
      self.run_point_query(prog, f.slice_body, t_local, false, out)
      guard self.body_match_count > 0 else { continue }
      // 2. Resolve any discrete ModulateControl / Instruments wrapping the Slice.
      let mut outer_ctrl_slot = scratch
      let mut outer_ctrl_mask = f.ctrl_mask
      let mut outer_bus_mask = f.bus_mask
      if f.ctrl_layer_len > 0 {
        let masks = self.resolve_ctrl_layers(
          prog, f, scratch, leaf_ctrl_scratch, sub_w, out,
        )
        outer_ctrl_slot = leaf_ctrl_scratch
        outer_ctrl_mask = masks.ctrl_mask
        outer_bus_mask = masks.bus_mask
      }
      let outer_voice = if f.voice_len > 0 {
        self.resolve_voice_layers(prog, scratch, f.voice_len, sub_w, -1, out)
      } else {
        -1
      }
      let outer_c = outer_ctrl_slot * MAX_VM_CONTROLS
      for mi in 0..<self.body_match_count {
        guard out.count < out.rows.length() else {
          out.truncated = true
          break
        }
        let bm = self.body_matches[mi]
        let bm_c = mi * MAX_VM_CONTROLS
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
        let mut mask = bm.ctrl_mask
        let mut m = mask
        let mut s = 0
        while m != 0U {
          if (m & 1U) != 0U {
            row.ctrl_vals[s] = self.body_ctrl_vals[bm_c + s]
          }
          m = m >> 1
          s += 1
        }
        if begin_slot >= 0 {
          row.ctrl_vals[begin_slot] = slice_begin
          mask = mask | (1U << begin_slot)
        }
        if end_slot >= 0 {
          row.ctrl_vals[end_slot] = slice_end
          mask = mask | (1U << end_slot)
        }
        let mut bmask = bm.bus_mask
        let mut bmm = bmask
        let mut bs = 0
        while bmm != 0U {
          if (bmm & 1U) != 0U {
            row.bus_bindings[bs] = self.body_bus_bindings[bm_c + bs]
          }
          bmm = bmm >> 1
          bs += 1
        }
        let mut fm = outer_ctrl_mask
        let mut fs = 0
        while fm != 0U {
          if (fm & 1U) != 0U {
            let bit = 1U << fs
            if prog.control_keys[fs].nesting() is Multiply {
              if (mask & bit) != 0U {
                row.ctrl_vals[fs] = row.ctrl_vals[fs] *
                  self.ctrl_vals[outer_c + fs]
              } else {
                row.ctrl_vals[fs] = self.ctrl_vals[outer_c + fs]
                mask = mask | bit
              }
            } else {
              row.ctrl_vals[fs] = self.ctrl_vals[outer_c + fs]
              mask = mask | bit
              bmask = bmask & bit.lnot()
            }
          }
          fm = fm >> 1
          fs += 1
        }
        let mut fbm = outer_bus_mask
        let mut fbs = 0
        while fbm != 0U {
          if (fbm & 1U) != 0U {
            let bit = 1U << fbs
            row.bus_bindings[fbs] = self.bus_bindings[outer_c + fbs]
            bmask = bmask | bit
            if !(prog.control_keys[fbs].nesting() is Multiply) {
              mask = mask & bit.lnot()
            }
          }
          fbm = fbm >> 1
          fbs += 1
        }
        row.ctrl_mask = mask
        row.bus_mask = bmask
        let mut rlen = 0
        let cur_r = scratch * MAX_VM_REFS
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
/// and `Slice` body lookup). Runs until `self.sp == sp_base`.
fn TransformVM::eval_stack(
  self : TransformVM,
  prog : VmProgram,
  sp_base : Int32,
  out : VmOutBuf,
) -> Unit raise @pattern.QueryError {
  while self.sp > sp_base {
    self.sp -= 1
    let cur = self.frames[self.sp]
    let scratch = if cur.is_point { MAX_VM_FRAMES + 1 } else { MAX_VM_FRAMES }
    self.copy_env(scratch, self.sp, cur)
    if !cur.is_point && cur.query.is_empty() {
      continue
    }
    match prog.ops[cur.node] {
      OpSilence => ()
      OpPlay(sid, pitch, atom_idx) =>
        if !cur.is_point {
          self.emit_leaf(prog, cur, sid, pitch, atom_idx, out)
        } else if self.body_match_count < MAX_VM_POINT_MATCHES {
          let mut keep = true
          if cur.degrade_len > 0 {
            let c = cycle_of_point(cur.query.start, cur.before)
            let w_out = cur.map_span(
              @time.Span(
                @time.Rational::from_int64(c),
                @time.Rational::from_int64(c + 1L),
              ),
            )
            keep = self.degrades_survive(scratch, cur.degrade_len, w_out)
          }
          if keep {
            let own_slot = self.sp
            let mut resolved_ctrl_slot = own_slot
            let mut final_cm = cur.ctrl_mask
            let mut final_bm = cur.bus_mask
            let mut final_sid = sid
            if cur.ctrl_layer_len > 0 || cur.voice_len > 0 {
              let c = cycle_of_point(cur.query.start, cur.before)
              let w_out = cur.map_span(
                @time.Span(
                  @time.Rational::from_int64(c),
                  @time.Rational::from_int64(c + 1L),
                ),
              )
              self.sp = own_slot + 1
              if cur.ctrl_layer_len > 0 {
                let masks = self.resolve_ctrl_layers(
                  prog,
                  cur,
                  own_slot,
                  MAX_VM_FRAMES + 2,
                  w_out,
                  out,
                )
                resolved_ctrl_slot = MAX_VM_FRAMES + 2
                final_cm = masks.ctrl_mask
                final_bm = masks.bus_mask
              }
              if cur.voice_len > 0 {
                final_sid = self.resolve_voice_layers(
                  prog,
                  own_slot,
                  cur.voice_len,
                  w_out,
                  sid,
                  out,
                )
              }
              self.sp = own_slot
            }
            let src_c = resolved_ctrl_slot * MAX_VM_CONTROLS
            let src_r = own_slot * MAX_VM_REFS
            let mi = self.body_match_count
            self.body_matches[mi] = {
              sound_idx: final_sid,
              pitch,
              atom_idx,
              ctrl_mask: final_cm,
              bus_mask: final_bm,
              ref_len: cur.ref_len,
            }
            let dst_c = mi * MAX_VM_CONTROLS
            let mut m = final_cm
            let mut s = 0
            while m != 0U {
              if (m & 1U) != 0U {
                self.body_ctrl_vals[dst_c + s] = self.ctrl_vals[src_c + s]
              }
              m = m >> 1
              s += 1
            }
            let mut bm = final_bm
            let mut bs = 0
            while bm != 0U {
              if (bm & 1U) != 0U {
                self.body_bus_bindings[dst_c + bs] = self.bus_bindings[src_c +
                  bs]
              }
              bm = bm >> 1
              bs += 1
            }
            let dst_r = mi * MAX_VM_REFS
            for ri in 0..<cur.ref_len {
              self.body_ref_ids[dst_r + ri] = self.ref_ids[src_r + ri]
            }
            self.body_match_count = mi + 1
          }
        }
      OpVoice(vid) =>
        if cur.is_point {
          let mut keep = true
          if cur.degrade_len > 0 {
            let c = cycle_of_point(cur.query.start, cur.before)
            let w_out = cur.map_span(
              @time.Span(
                @time.Rational::from_int64(c),
                @time.Rational::from_int64(c + 1L),
              ),
            )
            keep = self.degrades_survive(scratch, cur.degrade_len, w_out)
          }
          if keep {
            self.resolved_voice = vid
          }
        }
      OpCtrlVal(slot, is_mul, val) =>
        if cur.is_point && self.ctrl_match_count < MAX_VM_POINT_MATCHES {
          self.ctrl_matches[self.ctrl_match_count] = {
            slot,
            is_mul,
            is_bus: false,
            val,
            bus_id: -1,
          }
          self.ctrl_match_count += 1
        }
      OpCtrlBus(slot, bus_id) =>
        if cur.is_point && self.ctrl_match_count < MAX_VM_POINT_MATCHES {
          self.ctrl_matches[self.ctrl_match_count] = {
            slot,
            is_mul: false,
            is_bus: true,
            val: 0.0,
            bus_id,
          }
          self.ctrl_match_count += 1
        }
      OpSliceIdx(begin, end) =>
        if !cur.is_point {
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
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cr = @time.Rational::from_int64(c)
            let cs = @time.Span(cr, @time.Rational::from_int64(c + 1L))
            if span_overlaps(cur.query, cs) {
              let cp = span_clip(cur.query, cs)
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
            c -= 1L
          }
        }
      }
      OpScale(child, f) => {
        let inv = rat_div(@time.Rational::one(), f)
        self.push_from(
          scratch,
          {
            ..cur,
            node: child,
            query: @time.Span(
              rat_mul(cur.query.start, f),
              rat_mul(cur.query.end, f),
            ),
            scale: rat_mul(cur.scale, inv),
            age_scale: rat_mul(cur.age_scale, inv),
          },
          out,
        )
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
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cs = @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            )
            if span_overlaps(cur.query, cs) {
              let cp = span_clip(cur.query, cs)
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
            c -= 1L
          }
        }
      OpIter(child, n) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let rot = @clock_grid.rotation(c, n)
          let shift = rat_checked(rot, n)
          self.push_shifted(scratch, cur, child, cur.query, shift, out)
        } else {
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cs = @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            )
            if span_overlaps(cur.query, cs) {
              let cp = span_clip(cur.query, cs)
              let rot = @clock_grid.rotation(c, n)
              let shift = rat_checked(rot, n)
              self.push_shifted(scratch, cur, child, cp, shift, out)
            }
            c -= 1L
          }
        }
      OpLoopCycle(child, start, cycles) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let off = @clock_grid.loop_offset(c, start, cycles)
          let shift = @time.Rational::from_int64(off)
          self.push_shifted(scratch, cur, child, cur.query, shift, out)
        } else {
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cs = @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            )
            if span_overlaps(cur.query, cs) {
              let cp = span_clip(cur.query, cs)
              let off = @clock_grid.loop_offset(c, start, cycles)
              let shift = @time.Rational::from_int64(off)
              self.push_shifted(scratch, cur, child, cp, shift, out)
            }
            c -= 1L
          }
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
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cr = @time.Rational::from_int64(c)
            let cs = @time.Span(cr, @time.Rational::from_int64(c + 1L))
            if span_overlaps(cur.query, cs) {
              let cp = span_clip(cur.query, cs)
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
            c -= 1L
          }
        }
      OpPly(child, n) =>
        self.push_from(
          scratch,
          {
            ..cur,
            node: child,
            ply: if cur.is_point {
              cur.ply
            } else {
              cur.ply * n
            },
          },
          out,
        )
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
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cs = @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            )
            if span_overlaps(cur.query, cs) {
              self.push_from(
                scratch,
                {
                  ..cur,
                  node: if @clock_grid.rotation(c, n) == 0L {
                    b
                  } else {
                    a
                  },
                  query: span_clip(cur.query, cs),
                },
                out,
              )
            }
            c -= 1L
          }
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
          let lo_c = cur.query.start.floor()
          let hi_c = cur.query.end.floor()
          let mut c = hi_c
          while c >= lo_c {
            let cr = @time.Rational::from_int64(c)
            let cs = @time.Span(cr, @time.Rational::from_int64(c + 1L))
            if span_overlaps(cur.query, cs) {
              let cp = span_clip(cur.query, cs)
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
            c -= 1L
          }
        }
      }
      OpDegrade(child, seed, threshold) => {
        self.degrades[scratch * MAX_VM_DEGRADES + cur.degrade_len] = {
          seed,
          threshold,
          scale: cur.scale,
          offset: cur.offset,
        }
        self.push_from(
          scratch,
          { ..cur, node: child, degrade_len: cur.degrade_len + 1, },
          out,
        )
      }
      OpInstruments(child, voice_root) => {
        self.voices[scratch * MAX_VM_VOICE_LAYERS + cur.voice_len] = {
          root: voice_root,
          scale: cur.scale,
          offset: cur.offset,
          age_scale: cur.age_scale,
          age_offset: cur.age_offset,
        }
        self.push_from(
          scratch,
          { ..cur, node: child, voice_len: cur.voice_len + 1, },
          out,
        )
      }
      OpSlice(body, idx_root, begin_slot, end_slot) =>
        if cur.is_point {
          self.push_from(scratch, { ..cur, node: body, }, out)
        } else {
          self.push_from(
            scratch,
            {
              ..cur,
              node: idx_root,
              slice_body: body,
              slice_scale: cur.scale,
              slice_offset: cur.offset,
              slice_begin_slot: begin_slot,
              slice_end_slot: end_slot,
            },
            out,
          )
        }
      OpRef(child, ref_id) => {
        self.ref_ids[scratch * MAX_VM_REFS + cur.ref_len] = ref_id
        self.push_from(
          scratch,
          { ..cur, node: child, ref_len: cur.ref_len + 1, },
          out,
        )
      }
      OpSetCtrl(child, slot, is_mul, v) => {
        let bit = 1U << slot
        let cur_idx = scratch * MAX_VM_CONTROLS + slot
        let mut next_mask = cur.ctrl_mask
        if is_mul {
          if (cur.ctrl_mask & bit) != 0U {
            self.ctrl_vals[cur_idx] = self.ctrl_vals[cur_idx] * v
          } else {
            self.ctrl_vals[cur_idx] = v
            next_mask = cur.ctrl_mask | bit
          }
        } else if ((cur.ctrl_mask | cur.bus_mask) & bit) == 0U {
          self.ctrl_vals[cur_idx] = v
          next_mask = cur.ctrl_mask | bit
        }
        self.push_from(
          scratch,
          { ..cur, node: child, ctrl_mask: next_mask, },
          out,
        )
      }
      OpFollow(child, slot, bus_id) => {
        let bit = 1U << slot
        let is_mul = prog.control_keys[slot].nesting() is Multiply
        let blocked = if is_mul {
          (cur.bus_mask & bit) != 0U
        } else {
          ((cur.ctrl_mask | cur.bus_mask) & bit) != 0U
        }
        let mut next_mask = cur.bus_mask
        if !blocked {
          self.bus_bindings[scratch * MAX_VM_CONTROLS + slot] = if prog.buses[bus_id].shape
            is Ramp {
            { bus_id, scale: cur.age_scale, offset: cur.age_offset, }
          } else {
            { bus_id, scale: cur.scale, offset: cur.offset, }
          }
          next_mask = cur.bus_mask | bit
        }
        self.push_from(
          scratch,
          { ..cur, node: child, bus_mask: next_mask, },
          out,
        )
      }
      OpModCtrl(child, ctrl_root) => {
        self.ctrl_layers[scratch * MAX_VM_CTRL_LAYERS + cur.ctrl_layer_len] = {
          root: ctrl_root,
          scale: cur.scale,
          offset: cur.offset,
          age_scale: cur.age_scale,
          age_offset: cur.age_offset,
        }
        self.push_from(
          scratch,
          { ..cur, node: child, ctrl_layer_len: cur.ctrl_layer_len + 1, },
          out,
        )
      }
    }
  }
}

///|
/// Hot-path query into a pre-allocated `VmOutBuf`: zero recursion, zero
/// bottom-up rewrites, and zero Native C heap allocations.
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
  let zero = @time.Rational::zero()
  match prog.mode {
    VmLoop(root) => {
      self.frames[0] = {
        node: root,
        query: span,
        scale: one,
        offset: zero,
        age_scale: one,
        age_offset: zero,
        ply: 1,
        ctrl_mask: 0U,
        bus_mask: 0U,
        ref_len: 0,
        degrade_len: 0,
        voice_len: 0,
        ctrl_layer_len: 0,
        slice_body: -1,
        slice_scale: one,
        slice_offset: zero,
        slice_begin_slot: -1,
        slice_end_slot: -1,
        is_point: false,
        before: false,
      }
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
          self.frames[0] = {
            node: sec.root,
            query: @time.Span(local_start, local_end),
            scale: inv_rate,
            offset: sec_start,
            age_scale: inv_rate,
            age_offset: sec_start,
            ply: 1,
            ctrl_mask: 0U,
            bus_mask: 0U,
            ref_len: 0,
            degrade_len: 0,
            voice_len: 0,
            ctrl_layer_len: 0,
            slice_body: -1,
            slice_scale: one,
            slice_offset: zero,
            slice_begin_slot: -1,
            slice_end_slot: -1,
            is_point: false,
            before: false,
          }
          self.sp = 1
          self.eval_stack(prog, 0, out)
        }
      }
    }
  }
  out.count
}

///|
/// Convenience query returning materialized `VmEvent`s.
pub fn TransformVM::query_events(
  self : TransformVM,
  prog : VmProgram,
  span : @time.Span,
  capacity~ : Int32 = 256,
) -> Array[VmEvent] raise @pattern.QueryError {
  let buf = VmOutBuf(capacity~)
  let n = self.query(prog, span, buf)
  Array::makei(n, i => buf.rows[i].to_event(prog))
}

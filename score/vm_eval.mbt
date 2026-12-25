///|
fn rat_add(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise VmQueryError {
  a.add_checked(b) catch {
    _ => raise TimeOverflow
  }
}

///|
fn rat_sub(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise VmQueryError {
  a.sub_checked(b) catch {
    _ => raise TimeOverflow
  }
}

///|
fn rat_mul(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise VmQueryError {
  a.mul_checked(b) catch {
    _ => raise TimeOverflow
  }
}

///|
fn rat_div(
  a : @time.Rational,
  b : @time.Rational,
) -> @time.Rational raise VmQueryError {
  a.div_checked(b) catch {
    _ => raise TimeOverflow
  }
}

///|
fn rat_neg(a : @time.Rational) -> @time.Rational raise VmQueryError {
  a.neg_checked() catch {
    _ => raise TimeOverflow
  }
}

///|
fn rat_checked(n : Int64, d : Int64) -> @time.Rational raise VmQueryError {
  @time.Rational::checked(n, d) catch {
    _ => raise TimeOverflow
  }
}

///|
fn Affine::map_point(
  self : Affine,
  pt : @time.Rational,
) -> @time.Rational raise VmQueryError {
  rat_add(rat_mul(self.scale, pt), self.offset)
}

///|
fn Affine::map_span(
  self : Affine,
  span : @time.Span,
) -> @time.Span raise VmQueryError {
  let a = self.map_point(span.start)
  let b = self.map_point(span.end)
  if self.is_reversed() {
    @time.Span(b, a)
  } else {
    @time.Span(a, b)
  }
}

///|
fn Affine::inv_point(
  self : Affine,
  t_out : @time.Rational,
) -> @time.Rational raise VmQueryError {
  rat_div(rat_sub(t_out, self.offset), self.scale)
}

///|
fn Affine::scale_by(
  self : Affine,
  inv_factor : @time.Rational,
) -> Affine raise VmQueryError {
  { scale: rat_mul(self.scale, inv_factor), offset: self.offset, }
}

///|
fn Affine::shift_by(
  self : Affine,
  shift : @time.Rational,
) -> Affine raise VmQueryError {
  {
    scale: self.scale,
    offset: rat_sub(self.offset, rat_mul(self.scale, shift)),
  }
}

///|
fn Affine::reflect_around(
  self : Affine,
  anchor : @time.Rational,
) -> Affine raise VmQueryError {
  {
    scale: rat_neg(self.scale),
    offset: rat_add(rat_mul(self.scale, anchor), self.offset),
  }
}

///|
fn Affine::subslot(
  self : Affine,
  cr : @time.Rational,
  slo : @time.Rational,
  inv_slot : @time.Rational,
) -> Affine raise VmQueryError {
  {
    scale: rat_mul(self.scale, inv_slot),
    offset: rat_add(
      rat_mul(self.scale, rat_sub(slo, rat_mul(cr, inv_slot))),
      self.offset,
    ),
  }
}

///|
fn VmBus::eval_affine(
  self : VmBus,
  affine : Affine,
  t_out : @time.Rational,
) -> Double raise VmQueryError {
  self.eval(affine.inv_point(t_out), before=affine.is_reversed())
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
) -> @time.Span raise VmQueryError {
  span.shift(offset) catch {
    _ => raise TimeOverflow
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
/// Compute the event `whole` span visible to a layer (`Degrade` or
/// `Instruments`) that was entered when `cur.ply == outer_ply`.
fn ply_sub_span(
  w_out : @time.Span,
  total_ply : Int32,
  kk : Int32,
  outer_ply : Int32,
) -> @time.Span raise VmQueryError {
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
) -> Bool raise VmQueryError {
  let local_start = self.time.inv_point(self.time.edge_of(out_whole))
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
  range : TrailRange,
  w_out : @time.Span,
  total_ply : Int32,
  kk : Int32,
) -> Bool raise VmQueryError {
  for d in range.base..<range.end {
    let entry = self.degrade_trail[d]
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
  cur : FrameHdr,
) -> Bool raise VmQueryError {
  if cur.degrades.is_empty() {
    return true
  }
  let c = cycle_of_point(cur.query.start, cur.before)
  let w_out = cur.time.map_span(
    @time.Span(
      @time.Rational::from_int64(c),
      @time.Rational::from_int64(c + 1L),
    ),
  )
  self.degrades_survive_ply(cur.degrades, w_out, 1, 0)
}

///|
/// Push a single continuation frame for any remaining cycles `[next_c, query.end)`
/// so multi-cycle queries and high `Fast` factors use O(tree depth) stack space.
fn TransformVM::push_remaining_cycles(
  self : TransformVM,
  cur : FrameHdr,
  next_c : Int64,
) -> Unit raise VmQueryError {
  let next_start = @time.Rational::from_int64(next_c)
  if cur.query.end > next_start {
    self.frames.push({ ..cur, query: @time.Span(next_start, cur.query.end), })
  }
}

///|
fn TransformVM::push_subslot(
  self : TransformVM,
  cur : FrameHdr,
  child : OpId,
  cr : @time.Rational,
  slo : @time.Rational,
  shi : @time.Rational,
  wi : Int64,
  tw : Int64,
) -> Unit raise VmQueryError {
  let inv_slot = rat_checked(wi, tw)
  let scale_slot = rat_checked(tw, wi)
  let next_time = cur.time.subslot(cr, slo, inv_slot)
  if cur.is_point {
    let pt = rat_add(rat_mul(rat_sub(cur.query.start, slo), scale_slot), cr)
    self.frames.push({
      ..cur,
      node: child,
      query: @time.Span(pt, pt),
      time: next_time,
    })
  } else {
    let ss = @time.Span(slo, shi)
    if span_overlaps(cur.query, ss) {
      let sp_sub = span_clip(cur.query, ss)
      self.frames.push({
        ..cur,
        node: child,
        query: @time.Span(
          rat_add(rat_mul(rat_sub(sp_sub.start, slo), scale_slot), cr),
          rat_add(rat_mul(rat_sub(sp_sub.end, slo), scale_slot), cr),
        ),
        time: next_time,
      })
    }
  }
}

///|
fn TransformVM::push_shifted(
  self : TransformVM,
  cur : FrameHdr,
  child : OpId,
  clipped : @time.Span,
  shift : @time.Rational,
) -> Unit raise VmQueryError {
  let next_time = cur.time.shift_by(shift)
  if cur.is_point {
    let pt = rat_add(cur.query.start, shift)
    self.frames.push({
      ..cur,
      node: child,
      query: @time.Span(pt, pt),
      time: next_time,
    })
  } else {
    self.frames.push({
      ..cur,
      node: child,
      query: span_shift_q(clipped, shift),
      time: next_time,
    })
  }
}

///|
fn TransformVM::run_point_query(
  self : TransformVM,
  prog : VmProgram,
  root : OpId,
  t_local : @time.Rational,
  before : Bool,
  time : Affine,
  age : Affine,
  out : VmOutBuf,
) -> Unit raise VmQueryError {
  let saved_sp = self.frames.len
  let saved_ctrl = self.ctrl_trail.len
  let saved_deg = self.degrade_trail.len
  let saved_voice = self.voice_trail.len
  let saved_ref = self.ref_trail.len
  let saved_slice = self.slice_trail.len
  self.frames.push(
    FrameHdr::make(
      root,
      @time.Span(t_local, t_local),
      time,
      age,
      TrailRange::at(saved_ctrl),
      TrailRange::at(saved_deg),
      TrailRange::at(saved_voice),
      TrailRange::at(saved_ref),
      saved_slice,
      true,
      before,
    ),
  )
  self.eval_stack(prog, saved_sp, out)
  self.ctrl_trail.rewind(saved_ctrl)
  self.degrade_trail.rewind(saved_deg)
  self.voice_trail.rewind(saved_voice)
  self.ref_trail.rewind(saved_ref)
  self.slice_trail.rewind(saved_slice)
}

///|
/// Apply a single resolved control value to `row` in outer-to-inner nesting
/// order (`Override`: outermost wins; `Multiply`: product of all layers).
fn apply_resolved_ctrl(
  prog : VmProgram,
  slot : CtrlSlot,
  val : Double,
  row : VmEventRow,
) -> Unit {
  if prog.control_keys[slot.0].nesting() is Multiply {
    if row.ctrl_mask.has(slot) {
      row.ctrl_vals[slot.0] = row.ctrl_vals[slot.0] * val
    } else {
      row.ctrl_vals[slot.0] = val
      row.ctrl_mask = row.ctrl_mask.insert(slot)
    }
  } else if !row.ctrl_mask.has(slot) {
    row.ctrl_vals[slot.0] = val
    row.ctrl_mask = row.ctrl_mask.insert(slot)
  }
}

///|
fn eval_bus_layer(
  prog : VmProgram,
  cl : VmCtrlLayer,
  t : @time.Rational,
) -> Double raise VmQueryError {
  let bus = prog.buses[cl.bus.0]
  bus.eval_affine(if bus.shape is Ramp { cl.age } else { cl.time }, t)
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
) -> Unit raise VmQueryError {
  match cl.kind {
    Static => apply_resolved_ctrl(prog, cl.slot, cl.value, row)
    Bus => apply_resolved_ctrl(prog, cl.slot, eval_bus_layer(prog, cl, t), row)
    Tree => {
      let t_local = cl.time.inv_point(t)
      self.ctrl_matches.clear()
      self.run_point_query(
        prog,
        cl.ctrl_root,
        t_local,
        cl.time.is_reversed(),
        cl.time,
        cl.age,
        out,
      )
      // Within a single ModulateControl layer, simultaneous matches on the same
      // control slot resolve last-wins (matching `merge_control` semantics).
      let mut tree_mask = CtrlMask::empty()
      for mi in 0..<self.ctrl_matches.len {
        let cm = self.ctrl_matches[mi]
        let val = match cm.kind {
          Bus => eval_bus_layer(prog, cm, t)
          Static | Tree => cm.value
        }
        self.tree_vals[cm.slot.0] = val
        tree_mask = tree_mask.insert(cm.slot)
      }
      while !tree_mask.is_empty() {
        let slot = tree_mask.first_slot()
        apply_resolved_ctrl(prog, slot, self.tree_vals[slot.0], row)
        tree_mask = tree_mask.without_lowest()
      }
    }
  }
}

///|
fn TransformVM::resolve_voice_layers(
  self : TransformVM,
  prog : VmProgram,
  voices : TrailRange,
  w_out : @time.Span,
  total_ply : Int32,
  kk : Int32,
  fallback_sid : SoundId,
  out : VmOutBuf,
) -> SoundId raise VmQueryError {
  for vi in voices.base..<voices.end {
    let vl = self.voice_trail[vi]
    let span = ply_sub_span(w_out, total_ply, kk, vl.outer_ply)
    let t_local = vl.time.inv_point(vl.time.edge_of(span))
    self.resolved_voice = SoundId::none()
    self.run_point_query(
      prog,
      vl.root,
      t_local,
      false,
      Affine::identity(),
      Affine::identity(),
      out,
    )
    if self.resolved_voice.is_some() {
      return self.resolved_voice
    }
  }
  fallback_sid
}

///|
/// Unified leaf emitter for both direct sound leaves (`!is_slice`) and slice
/// index leaves (`is_slice`), sharing cycle iteration, `Ply` subdivision,
/// `Degrade` filtering, `Instruments` voice resolution, and outer control/ref
/// application.
fn TransformVM::emit_leaf(
  self : TransformVM,
  prog : VmProgram,
  f : FrameHdr,
  is_slice : Bool,
  sound : SoundId,
  pitch : Double,
  atom : AtomId,
  slice_begin : Double,
  slice_end : Double,
  out : VmOutBuf,
) -> Unit raise VmQueryError {
  if is_slice && !f.slice.is_some() {
    return
  }
  let reversed = f.time.is_reversed()
  let lo_c = f.query.start.floor()
  let hi_c = f.query.end.floor()
  for c in lo_c..<=hi_c {
    let w_local = @time.Span(
      @time.Rational::from_int64(c),
      @time.Rational::from_int64(c + 1L),
    )
    guard span_overlaps(f.query, w_local) else { continue }
    let p_local = span_clip(f.query, w_local)
    let w_out = f.time.map_span(w_local)
    let p_out = f.time.map_span(p_local)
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
      guard self.degrades_survive_ply(f.degrades, w_out, n, kk) else {
        continue
      }
      let part = span_clip(sub_w, p_out)
      let fallback_sid = if is_slice { SoundId::none() } else { sound }
      let outer_voice = if !f.voices.is_empty() {
        self.resolve_voice_layers(
          prog,
          f.voices,
          w_out,
          n,
          kk,
          fallback_sid,
          out,
        )
      } else {
        fallback_sid
      }
      if !is_slice {
        guard out.count < out.rows.length() else {
          out.truncated = true
          return
        }
        let row = out.rows[out.count]
        row.whole = sub_w
        row.part = part
        row.sound = outer_voice
        row.pitch = pitch
        row.reversed = reversed
        row.atom = atom
        row.ctrl_mask = CtrlMask::empty()
        for ci in f.ctrls.base..<f.ctrls.end {
          self.eval_ctrl_layer(prog, self.ctrl_trail[ci], part.start, row, out)
        }
        let mut rlen = 0
        for ri in f.refs.base..<f.refs.end {
          row.refs[rlen] = self.ref_trail[ri]
          rlen += 1
        }
        row.ref_len = rlen
        out.count += 1
      } else {
        let se = self.slice_trail[f.slice.0]
        let t_local = se.time.inv_point(se.time.edge_of(sub_w))
        self.body_matches.clear()
        self.body_ctrl_pool.clear()
        self.body_ref_pool.clear()
        self.run_point_query(
          prog,
          se.body,
          t_local,
          false,
          se.time,
          se.age,
          out,
        )
        for mi in 0..<self.body_matches.len {
          guard out.count < out.rows.length() else {
            out.truncated = true
            return
          }
          let bm = self.body_matches[mi]
          let row = out.rows[out.count]
          row.whole = sub_w
          row.part = part
          row.sound = if outer_voice.is_some() { outer_voice } else { bm.sound }
          row.pitch = bm.pitch
          row.reversed = reversed
          row.atom = bm.atom
          row.ctrl_mask = CtrlMask::empty()
          // Evaluate outer controls -> Slice Begin/End -> inner body controls
          // in exact outer-to-inner nesting order at `part.start`.
          for ci in f.ctrls.base..<f.ctrls.end {
            self.eval_ctrl_layer(
              prog,
              self.ctrl_trail[ci],
              part.start,
              row,
              out,
            )
          }
          if se.begin_slot.is_some() {
            apply_resolved_ctrl(prog, se.begin_slot, slice_begin, row)
          }
          if se.end_slot.is_some() {
            apply_resolved_ctrl(prog, se.end_slot, slice_end, row)
          }
          for ci in bm.ctrls.base..<bm.ctrls.end {
            self.eval_ctrl_layer(
              prog,
              self.body_ctrl_pool[ci],
              part.start,
              row,
              out,
            )
          }
          let mut rlen = 0
          for ri in f.refs.base..<f.refs.end {
            if rlen < MAX_VM_REFS {
              row.refs[rlen] = self.ref_trail[ri]
              rlen += 1
            }
          }
          for ri in bm.refs.base..<bm.refs.end {
            if rlen < MAX_VM_REFS {
              row.refs[rlen] = self.body_ref_pool[ri]
              rlen += 1
            }
          }
          row.ref_len = rlen
          out.count += 1
        }
      }
    }
  }
}

///|
/// Single unified stack-VM interpreter for interval queries (`!is_point`)
/// and point-lookups (`is_point`: `Instruments`, `ModulateControl`, and
/// `Slice` body/index lookup). Runs until `self.frames.len == sp_base`.
fn TransformVM::eval_stack(
  self : TransformVM,
  prog : VmProgram,
  sp_base : Int32,
  out : VmOutBuf,
) -> Unit raise VmQueryError {
  while self.frames.len > sp_base {
    let top = self.frames.len - 1
    let cur = self.frames[top]
    // Rewind flat LIFO environment trails to this frame's exact watermarks.
    self.ctrl_trail.rewind(cur.ctrls.end)
    self.degrade_trail.rewind(cur.degrades.end)
    self.voice_trail.rewind(cur.voices.end)
    self.ref_trail.rewind(cur.refs.end)
    self.slice_trail.rewind(cur.slice_end)
    if !cur.is_point && cur.query.is_empty() {
      self.frames.rewind(top)
      continue
    }
    // Single-child environment transforms update the top frame in place
    // with O(1) trail append and zero copying.
    match prog.ops[cur.node.0] {
      OpScale(child~, factor~) => {
        let inv = rat_div(@time.Rational::one(), factor)
        self.frames[top] = {
          ..cur,
          node: child,
          query: @time.Span(
            rat_mul(cur.query.start, factor),
            rat_mul(cur.query.end, factor),
          ),
          time: cur.time.scale_by(inv),
          age: cur.age.scale_by(inv),
        }
        continue
      }
      OpPly(child~, count~) => {
        self.frames[top] = {
          ..cur,
          node: child,
          ply: if cur.is_point {
            cur.ply
          } else {
            cur.ply * count
          },
          ply_rev: if cur.is_point {
            cur.ply_rev
          } else if cur.ply == 1 {
            cur.time.is_reversed()
          } else {
            cur.ply_rev
          },
        }
        continue
      }
      OpDegrade(child~, seed~, threshold~) => {
        self.degrade_trail.push({
          seed,
          threshold,
          time: cur.time,
          outer_ply: cur.ply,
        })
        self.frames[top] = {
          ..cur,
          node: child,
          degrades: cur.degrades.with_end(self.degrade_trail.len),
        }
        continue
      }
      OpInstruments(child~, voices~) => {
        self.voice_trail.push({
          root: voices,
          time: cur.time,
          outer_ply: cur.ply,
        })
        self.frames[top] = {
          ..cur,
          node: child,
          voices: cur.voices.with_end(self.voice_trail.len),
        }
        continue
      }
      OpRef(child~, ref_id~) => {
        self.ref_trail.push(ref_id)
        self.frames[top] = {
          ..cur,
          node: child,
          refs: cur.refs.with_end(self.ref_trail.len),
        }
        continue
      }
      OpSetCtrl(child~, slot~, value~) => {
        self.ctrl_trail.push(VmCtrlLayer::static_val(slot, value))
        self.frames[top] = {
          ..cur,
          node: child,
          ctrls: cur.ctrls.with_end(self.ctrl_trail.len),
        }
        continue
      }
      OpFollow(child~, slot~, bus~) => {
        self.ctrl_trail.push(
          VmCtrlLayer::bus_layer(slot, bus, cur.time, cur.age),
        )
        self.frames[top] = {
          ..cur,
          node: child,
          ctrls: cur.ctrls.with_end(self.ctrl_trail.len),
        }
        continue
      }
      OpModCtrl(child~, ctrl~) => {
        self.ctrl_trail.push(VmCtrlLayer::tree_layer(ctrl, cur.time, cur.age))
        self.frames[top] = {
          ..cur,
          node: child,
          ctrls: cur.ctrls.with_end(self.ctrl_trail.len),
        }
        continue
      }
      OpSlice(body~, idx~, begin_slot~, end_slot~) if !cur.is_point => {
        let sidx = SliceId(self.slice_trail.len)
        self.slice_trail.push({
          body,
          time: cur.time,
          age: cur.age,
          begin_slot,
          end_slot,
        })
        self.frames[top] = {
          ..cur,
          node: idx,
          slice: sidx,
          slice_end: self.slice_trail.len,
        }
        continue
      }
      _ => ()
    }
    self.frames.rewind(top)
    match prog.ops[cur.node.0] {
      OpSilence => ()
      OpPlay(sound~, pitch~, atom~) =>
        if !cur.is_point {
          self.emit_leaf(prog, cur, false, sound, pitch, atom, 0.0, 1.0, out)
        } else if self.point_survives_degrades(cur) {
          let mut final_sid = sound
          if !cur.voices.is_empty() {
            let c = cycle_of_point(cur.query.start, cur.before)
            let w_out = cur.time.map_span(
              @time.Span(
                @time.Rational::from_int64(c),
                @time.Rational::from_int64(c + 1L),
              ),
            )
            final_sid = self.resolve_voice_layers(
              prog,
              cur.voices,
              w_out,
              1,
              0,
              sound,
              out,
            )
          }
          let ctrls = self.body_ctrl_pool.append_range(
            self.ctrl_trail,
            cur.ctrls,
          )
          let refs = self.body_ref_pool.append_range(self.ref_trail, cur.refs)
          self.body_matches.push({ sound: final_sid, pitch, atom, ctrls, refs, })
        }
      OpVoice(sound~) =>
        if cur.is_point && self.point_survives_degrades(cur) {
          self.resolved_voice = sound
        }
      OpCtrlVal(slot~, value~) =>
        if cur.is_point && self.point_survives_degrades(cur) {
          self.ctrl_matches.push(VmCtrlLayer::static_val(slot, value))
        }
      OpCtrlBus(slot~, bus~) =>
        if cur.is_point && self.point_survives_degrades(cur) {
          self.ctrl_matches.push(
            VmCtrlLayer::bus_layer(slot, bus, cur.time, cur.age),
          )
        }
      OpSliceIdx(begin~, end~) =>
        if cur.is_point {
          if self.point_survives_degrades(cur) {
            self.slice_idx_hits += 1
          }
        } else {
          self.emit_leaf(
            prog,
            cur,
            true,
            SoundId::none(),
            0.0,
            AtomId::none(),
            begin,
            end,
            out,
          )
        }
      OpStack(start~, len~) => {
        let mut i = len - 1
        while i >= 0 {
          self.frames.push({ ..cur, node: prog.children[start + i], })
          i -= 1
        }
      }
      OpWeighted(start~, len~, total_weight~) => {
        guard len > 0 && total_weight > 0 else { continue }
        let tw = total_weight.to_int64()
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let cr = @time.Rational::from_int64(c)
          let pos = rat_mul(
            rat_sub(cur.query.start, cr),
            @time.Rational::from_int64(tw),
          )
          let mut cum = 0L
          for i in 0..<len {
            let wi = prog.weights[start + i].to_int64()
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
                cur,
                prog.children[start + i],
                cr,
                rat_add(cr, rat_checked(cum, tw)),
                rat_add(cr, rat_checked(next_cum, tw)),
                wi,
                tw,
              )
              break
            }
            cum = next_cum
          }
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
          let cr = @time.Rational::from_int64(c)
          let cp = span_clip(
            cur.query,
            @time.Span(cr, @time.Rational::from_int64(c + 1L)),
          )
          let mut cum_end = tw
          let mut i = len - 1
          while i >= 0 {
            let wi = prog.weights[start + i].to_int64()
            let cum_start = cum_end - wi
            self.push_subslot(
              { ..cur, query: cp, },
              prog.children[start + i],
              cr,
              rat_add(cr, rat_checked(cum_start, tw)),
              rat_add(cr, rat_checked(cum_end, tw)),
              wi,
              tw,
            )
            cum_end = cum_start
            i -= 1
          }
        }
      }
      OpRev(child~) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let anchor = @time.Rational::from_int64(2L * c + 1L)
          let pt = rat_sub(anchor, cur.query.start)
          self.frames.push({
            ..cur,
            node: child,
            query: @time.Span(pt, pt),
            time: cur.time.reflect_around(anchor),
            before: !cur.before,
          })
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          let anchor = @time.Rational::from_int64(2L * c + 1L)
          self.frames.push({
            ..cur,
            node: child,
            query: @time.Span(
              rat_sub(anchor, cp.end),
              rat_sub(anchor, cp.start),
            ),
            time: cur.time.reflect_around(anchor),
          })
        }
      OpIter(child~, cycles~) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let shift = rat_checked(@clock_grid.rotation(c, cycles), cycles)
          self.push_shifted(cur, child, cur.query, shift)
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          let shift = rat_checked(@clock_grid.rotation(c, cycles), cycles)
          self.push_shifted(cur, child, cp, shift)
        }
      OpLoopCycle(child~, start~, cycles~) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          let shift = @time.Rational::from_int64(
            @clock_grid.loop_offset(c, start, cycles),
          )
          self.push_shifted(cur, child, cur.query, shift)
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          let shift = @time.Rational::from_int64(
            @clock_grid.loop_offset(c, start, cycles),
          )
          self.push_shifted(cur, child, cp, shift)
        }
      OpScramble(child~, slots~, threshold~, seed~) =>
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
          self.push_shifted(cur, child, cur.query, rat_checked(off, slots))
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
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
              self.push_shifted(cur, child, sp_sub, rat_checked(off, slots))
            }
            k -= 1L
          }
        }
      OpEvery(base~, alt~, cycles~) =>
        if cur.is_point {
          let c = cycle_of_point(cur.query.start, cur.before)
          self.frames.push({
            ..cur,
            node: if @clock_grid.rotation(c, cycles) == 0L {
              alt
            } else {
              base
            },
          })
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
          let cp = span_clip(
            cur.query,
            @time.Span(
              @time.Rational::from_int64(c),
              @time.Rational::from_int64(c + 1L),
            ),
          )
          self.frames.push({
            ..cur,
            node: if @clock_grid.rotation(c, cycles) == 0L {
              alt
            } else {
              base
            },
            query: cp,
          })
        }
      OpEuclid(child~, rhythm~) => {
        let steps = rhythm.steps()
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
          if rhythm[idx] {
            self.push_subslot(
              cur,
              child,
              cr,
              rat_add(cr, rat_checked(idx.to_int64(), n64)),
              rat_add(cr, rat_checked(idx.to_int64() + 1L, n64)),
              1L,
              n64,
            )
          }
        } else {
          let c = cur.query.start.floor()
          self.push_remaining_cycles(cur, c + 1L)
          let cr = @time.Rational::from_int64(c)
          let cp = span_clip(
            cur.query,
            @time.Span(cr, @time.Rational::from_int64(c + 1L)),
          )
          let mut i = steps - 1
          while i >= 0 {
            if rhythm[i] {
              self.push_subslot(
                { ..cur, query: cp, },
                child,
                cr,
                rat_add(cr, rat_checked(i.to_int64(), n64)),
                rat_add(cr, rat_checked(i.to_int64() + 1L, n64)),
                1L,
                n64,
              )
            }
            i -= 1
          }
        }
      }
      OpSlice(body~, idx~, ..) => {
        // Point-mode nested slice: count active hits in the inner index
        // driver and duplicate the resolved `body` matches (zero pool copy).
        self.slice_idx_hits = 0
        self.run_point_query(
          prog,
          idx,
          cur.query.start,
          cur.before,
          Affine::identity(),
          Affine::identity(),
          out,
        )
        let hits = self.slice_idx_hits
        if hits > 0 {
          let start_bm = self.body_matches.len
          let sub_base = self.frames.len
          self.frames.push({ ..cur, node: body, })
          self.eval_stack(prog, sub_base, out)
          let added = self.body_matches.len - start_bm
          if hits > 1 && added > 0 {
            for _ in 1..<hits {
              for j in 0..<added {
                self.body_matches.push(self.body_matches[start_bm + j])
              }
            }
          }
        }
      }
      OpScale(..)
      | OpPly(..)
      | OpDegrade(..)
      | OpInstruments(..)
      | OpRef(..)
      | OpSetCtrl(..)
      | OpFollow(..)
      | OpModCtrl(..) => ()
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
) -> Int32 raise VmQueryError {
  out.count = 0
  out.truncated = false
  self.frames.clear()
  self.ctrl_trail.clear()
  self.degrade_trail.clear()
  self.voice_trail.clear()
  self.ref_trail.clear()
  self.slice_trail.clear()
  guard !span.is_empty() else { return 0 }
  let one = @time.Rational::one()
  match prog.mode {
    VmLoop(root) => {
      self.frames.push(
        FrameHdr::root(root, span, Affine::identity(), Affine::identity()),
      )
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
          let affine : Affine = {
            scale: rat_div(one, sec.rate),
            offset: sec_start,
          }
          self.frames.push(
            FrameHdr::root(
              sec.root,
              @time.Span(local_start, local_end),
              affine,
              affine,
            ),
          )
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
) -> Array[VmEvent] raise VmQueryError {
  let mut cap = if capacity > 0 { capacity } else { 1 }
  let max_cap = 65536
  for ;; {
    let buf = VmOutBuf(capacity=cap)
    let n = self.query(prog, span, buf)
    if !buf.is_truncated() {
      return Array::makei(n, i => buf.rows[i].to_event(prog))
    }
    if cap >= max_cap {
      raise BudgetExceeded
    }
    cap = if cap * 2 <= max_cap { cap * 2 } else { max_cap }
  }
}

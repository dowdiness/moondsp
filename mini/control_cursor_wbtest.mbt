///|
/// Test helper reading a single control key from a compiled `ScoreQuery` row
/// via the single-pass `ControlCursor` plus `Pan`/`Begin`/`End` row defaults.
fn test_read_control(
  q : @build.ScoreQuery,
  index : Int32,
  bus : @build.BusReader,
  key : @control.Control,
) -> @control.ControlValue {
  let target = key.encode()
  let inst_slot = @control.Control::encoded_instrument(target)
  let cursor = @build.control_cursor(bus)
  @build.begin_controls(cursor, q, index, instrument_slot=inst_slot)
  let mut value = @control.ControlValue::absent()
  while @build.next_control(cursor, q) {
    let code = @build.control_key_code(cursor)
    if code == target {
      value = @control.Control::apply_encoded(
        code,
        current=value,
        outer=@build.control_value(cursor),
      )
    }
  }
  if !value.is_absent() {
    return value
  }
  match key {
    Pan => @build.default_pan(q, index)
    Begin => @build.default_begin(q, index)
    End => @build.default_end(q, index)
    _ => value
  }
}

///|
fn host_catalog(
  instruments : Int32,
  params_per_instrument : Int32,
) -> (@sound.Catalog, Array[Array[@control.Control]]) raise {
  let mut catalog = @sound.Catalog::standard()
  let all_params : Array[Array[@control.Control]] = []
  for i in 0..<instruments {
    let builder = @sound.ControlTableBuilder()
    for p in 0..<params_per_instrument {
      let ownership : @sound.ControlOwnership = if p % 2 == 0 {
        VoiceFollow
      } else {
        VoiceOnset
      }
      ignore(builder.add("c\{p}", ownership~))
    }
    let table = builder.finish()
    catalog = catalog.add_instrument("h\{i}", controls=table)
    let sound = catalog.find("h\{i}").unwrap()
    let keys : Array[@control.Control] = []
    for p in 0..<table.length() {
      keys.push(table[p].key().in_bank(sound.slot))
    }
    all_params.push(keys)
  }
  (catalog, all_params)
}

///|
fn collect_cursor_rows(
  text : String,
  catalog : @sound.Catalog,
  inst_params : Array[Array[@control.Control]],
  lo : @time.Rational,
  hi : @time.Rational,
) -> (
  Array[(FixedArray[@control.ControlValue], FixedArray[@control.ControlValue])],
  Int32,
  Int32,
) raise {
  let score = finish_score(PlaybackInput::text(text, catalog~))
  let q = @build.query_buffer()
  let w = score.words
  let bus_cursor = @build.bus_reader()
  let cursor = @build.control_cursor(bus_cursor)
  let image = ScoreImage(w)
  let material = image.material_for_part(0)
  let members = material.member_count(image)
  let slot_to_idx : Map[Int32, Int32] = Map([])
  for idx in 0..<inst_params.length() {
    let sound = catalog.find("h\{idx}").unwrap()
    slot_to_idx[sound.slot] = idx
  }
  let pan_i = @control.Control::Pan.encode()
  let begin_i = @control.Control::Begin.encode()
  let end_i = @control.Control::End.encode()
  let collected : Array[
    (FixedArray[@control.ControlValue], FixedArray[@control.ControlValue]),
  ] = []
  for index in 0..<members {
    query_window(q, score, 0, index, lo, hi)
    for i in 0..<@build.row_count(q) {
      let sound = catalog.sound_at(@read.sound(q, i))
      let inst_slot = match sound.kind {
        Instrument => sound.slot
        Sample => -1
      }
      let param_keys : Array[@control.Control] = match
        slot_to_idx.get(inst_slot) {
        Some(idx) => inst_params[idx]
        None => []
      }
      let common = FixedArray::make(
        score_controls.length(),
        @control.ControlValue::absent(),
      )
      let params = FixedArray::make(
        param_keys.length(),
        @control.ControlValue::absent(),
      )
      @build.begin_controls(cursor, q, i, instrument_slot=inst_slot)
      while @build.next_control(cursor, q) {
        let code = @build.control_key_code(cursor)
        let outer = @build.control_value(cursor)
        if code < score_controls.length() {
          common[code] = @control.Control::apply_encoded(
            code,
            current=common[code],
            outer~,
          )
        } else {
          for p_idx in 0..<param_keys.length() {
            if param_keys[p_idx].encode() == code {
              params[p_idx] = outer
              break
            }
          }
        }
      }
      if common[pan_i].is_absent() {
        common[pan_i] = @build.default_pan(q, i)
      }
      if common[begin_i].is_absent() {
        common[begin_i] = @build.default_begin(q, i)
      }
      if common[end_i].is_absent() {
        common[end_i] = @build.default_end(q, i)
      }
      collected.push((common, params))
    }
  }
  let cursor_visits = @build.visits(bus_cursor)
  assert_true(
    cursor_visits <= score.cost.reads,
    msg="visits \{cursor_visits} > admitted \{score.cost.reads} in: \{text}",
  )
  (collected, score.cost.reads, cursor_visits)
}

///|
test "control cursor collects multiply, override, row defaults, and multi-instrument bitmasks" {
  let (catalog, inst_params) = host_catalog(33, 4)
  let lo = @time.Rational(0L, 1L)
  let hi = @time.Rational(2L, 45L)

  // Multiply (Gain & GateRatio) and Override (LowpassCutoff)
  let (rows1, _, _) = collect_cursor_rows(
    "note(\"60\").s(\"h0\").gain(0.5).gain(0.5).gate(0.5).gate(0.5).lpf(1200).lpf(600)",
    catalog, inst_params, lo, hi,
  )
  assert_eq(rows1.length(), 1)
  assert_eq(rows1[0].0[@control.Control::Gain.encode()].get(), Some(0.25))
  assert_eq(rows1[0].0[@control.Control::GateRatio.encode()].get(), Some(0.25))
  assert_eq(
    rows1[0].0[@control.Control::LowpassCutoff.encode()].get(),
    Some(600.0),
  )

  // Pan default from jux + explicit pan override
  let (rows_jux, _, _) = collect_cursor_rows(
    "note(\"60\").s(\"h0\").jux(rev())", catalog, inst_params, lo, hi,
  )
  assert_eq(rows_jux.length(), 2)
  assert_eq(rows_jux[0].0[@control.Control::Pan.encode()].get(), Some(-1.0))
  assert_eq(rows_jux[1].0[@control.Control::Pan.encode()].get(), Some(1.0))

  let (rows_jux_ov, _, _) = collect_cursor_rows(
    "note(\"60\").s(\"h0\").jux(rev()).pan(0.25)", catalog, inst_params, lo, hi,
  )
  assert_eq(rows_jux_ov.length(), 2)
  assert_eq(rows_jux_ov[0].0[@control.Control::Pan.encode()].get(), Some(0.25))
  assert_eq(rows_jux_ov[1].0[@control.Control::Pan.encode()].get(), Some(0.25))

  // Slice Begin/End defaults + explicit override
  let (rows_sl, _, _) = collect_cursor_rows(
    "s(\"bd\").slice(4, \"0 1 2 3\")", catalog, inst_params, lo, hi,
  )
  assert_eq(rows_sl.length(), 1)
  assert_eq(rows_sl[0].0[@control.Control::Begin.encode()].get(), Some(0.0))
  assert_eq(rows_sl[0].0[@control.Control::End.encode()].get(), Some(0.25))

  let (rows_sl_ov, _, _) = collect_cursor_rows(
    "s(\"bd\").slice(4, \"0 1 2 3\").begin(0.1).end(0.9)", catalog, inst_params,
    lo, hi,
  )
  assert_eq(rows_sl_ov.length(), 1)
  assert_eq(rows_sl_ov[0].0[@control.Control::Begin.encode()].get(), Some(0.1))
  assert_eq(rows_sl_ov[0].0[@control.Control::End.encode()].get(), Some(0.9))

  // Multi-instrument bitmask spanning low (<32) and high (>=32) slots
  let (rows_bm, _, _) = collect_cursor_rows(
    "stack(note(\"60\").s(\"h0\"), note(\"62\").s(\"h32\")).param(\"c0\", saw).param(\"c1\", 0.7).gain(0.5)",
    catalog, inst_params, lo, hi,
  )
  assert_eq(rows_bm.length(), 2)
  for r in rows_bm {
    assert_eq(r.0[@control.Control::Gain.encode()].get(), Some(0.5))
    assert_eq(r.1[0].get(), Some(0.0))
    assert_eq(r.1[1].get(), Some(0.7))
  }

  // Nested override of OnsetParam & FollowParam
  let (rows_ov, _, _) = collect_cursor_rows(
    "note(\"60\").s(\"h0\").param(\"c0\", 0.2).param(\"c0\", 0.8).param(\"c1\", 0.3).param(\"c1\", 0.9)",
    catalog, inst_params, lo, hi,
  )
  assert_eq(rows_ov.length(), 1)
  assert_eq(rows_ov[0].1[0].get(), Some(0.8))
  assert_eq(rows_ov[0].1[1].get(), Some(0.9))
}

///|
test "Issue #755: single-pass control cursor visits stay within bound for 0, 1, and 32 params" {
  let lo = @time.Rational(0L, 1L)
  let hi = @time.Rational(2L, 45L)

  // 0-param instrument
  let (cat0, p0) = host_catalog(1, 0)
  let (_, adm0, vis0) = collect_cursor_rows(
    "note(\"60\").s(\"h0\").gain(0.5).lpf(800)", cat0, p0, lo, hi,
  )
  assert_true(vis0 <= adm0)

  // 1-param instrument
  let (cat1, p1) = host_catalog(1, 1)
  let (_, adm1, vis1) = collect_cursor_rows(
    "note(\"60\").s(\"h0\").param(\"c0\", saw)", cat1, p1, lo, hi,
  )
  assert_true(vis1 <= adm1)

  // Issue #755 repro: 16 host instruments x 32 controls in one stack + 3 .param("cN", saw)
  let (cat32, p32) = host_catalog(16, 32)
  let layers : Array[String] = []
  for i in 0..<16 {
    layers.push("note(\"60\").s(\"h\{i}\")")
  }
  let repro = "stack(\{layers.join(",")}).param(\"c0\", saw).param(\"c1\", saw).param(\"c2\", saw)"
  let (rows32, adm32, vis32) = collect_cursor_rows(repro, cat32, p32, lo, hi)
  assert_eq(rows32.length(), 16)
  assert_eq(vis32, 96)
  assert_eq(adm32, 384)
  assert_true(vis32 <= adm32)

  // Verify visits do NOT grow when declared params grow from 3 to 32 on the same score
  let (cat3, p3) = host_catalog(16, 3)
  let (_, adm3, vis3) = collect_cursor_rows(repro, cat3, p3, lo, hi)
  assert_eq(vis32, vis3)
  assert_eq(adm32, adm3)
}

///|
test "transitions.mjs boundary score reads under Cost(1 + depth) + provider" {
  let layer = (count : Int32) => "note(\"67\")" + ".gain(0.9)".repeat(count)
  // Old candidate from transitions.mjs
  let old_layers = Array::make(29, layer(5)).join(",")
  let old_score = finish_score(
    PlaybackInput::text("bpm(120);delay(0.5);stack(\{old_layers})"),
  )
  assert_eq(old_score.cost.reads, 1740)

  // New candidate landing at exact 8120 reads, and shifted at exact 8122 reads
  let new_layers = Array::make(65, layer(8))
  new_layers.push(layer(13))
  new_layers.push(layer(5))
  let new_cand = finish_score(
    PlaybackInput::text("bpm(120);delay(0.5);stack(\{new_layers.join(",")})"),
  )
  assert_eq(new_cand.cost.reads, 8120)
  assert_true(new_cand.cost.calls.to_double() <= PLAYBACK_WORK_LIMIT)
  assert_true(new_cand.cost.passes.to_double() <= PLAYBACK_WORK_LIMIT)
  assert_true(new_cand.cost.events <= MAX_EVENTS_PER_QUERY)
  assert_true(new_cand.cost.emitted <= SCORE_ROWS)
  assert_true(new_cand.cost.depth <= PLAYBACK_DEPTH_LIMIT)

  let shifted_layers = Array::make(63, layer(8))
  shifted_layers.push(layer(7))
  shifted_layers.push(layer(9))
  shifted_layers.push(layer(13))
  shifted_layers.push(layer(5))
  let new_shifted = finish_score(
    PlaybackInput::text("bpm(120);stack(\{shifted_layers.join(",")})"),
  )
  assert_eq(new_shifted.cost.reads, 8122)
}

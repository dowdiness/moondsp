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
fn collect_and_verify_parity(
  text : String,
  catalog : @sound.Catalog,
  inst_params : Array[Array[@control.Control]],
  lo : @time.Rational,
  hi : @time.Rational,
) -> (Int32, Int32, Int32, Int32) raise {
  let score = finish_score(PlaybackInput::text(text, catalog~))
  let q = @build.query_buffer()
  let w = score.words
  let bus_cursor = @build.bus_reader()
  let bus_legacy = @build.bus_reader()
  let cursor = @build.control_cursor(bus_cursor)
  let image = ScoreImage(w)
  let material = image.material_for_part(0)
  let members = material.member_count(image)
  let mut onsets = 0
  let slot_to_idx : Map[Int32, Int32] = Map([])
  for idx in 0..<inst_params.length() {
    let sound = catalog.find("h\{idx}").unwrap()
    slot_to_idx[sound.slot] = idx
  }
  for index in 0..<members {
    query_window(q, score, 0, index, lo, hi)
    for i in 0..<@build.row_count(q) {
      onsets += 1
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
      for j in 0..<score_controls.length() {
        let expected = @build.control(q, i, bus_legacy, score_controls[j])
        assert_eq(
          common[j].get(),
          expected.get(),
          msg="common key \{j} mismatch in: \{text}",
        )
      }
      for p_idx in 0..<param_keys.length() {
        let expected = @build.control(q, i, bus_legacy, param_keys[p_idx])
        assert_eq(
          params[p_idx].get(),
          expected.get(),
          msg="param key \{p_idx} mismatch in: \{text}",
        )
      }
    }
  }
  let cursor_visits = @build.visits(bus_cursor)
  let legacy_visits = @build.visits(bus_legacy)
  assert_true(
    cursor_visits <= score.cost.reads,
    msg="visits \{cursor_visits} > admitted \{score.cost.reads} in: \{text}",
  )
  (onsets, score.cost.reads, cursor_visits, legacy_visits)
}

///|
test "control cursor parity across common controls, fallbacks, multiply, and bitmasks" {
  let (catalog, inst_params) = host_catalog(33, 4)
  let lo = @time.Rational(0L, 1L)
  let hi = @time.Rational(2L, 45L)
  let cases = [
    // Multiply (Gain & GateRatio) and Override
    "note(\"60\").s(\"h0\").gain(0.5).gain(0.5).gate(0.5).gate(0.5).lpf(1200).lpf(600)",
    // Pan fallback from jux + explicit pan override + gated every(2, pan)
     "note(\"60\").s(\"h0\").jux(rev())", "note(\"60\").s(\"h0\").jux(rev()).pan(0.25)",
    "note(\"60\").s(\"h0\").jux(rev()).every(2, pan(0.25))",
    // Slice Begin/End fallback + explicit override
     "s(\"bd\").slice(4, \"0 1 2 3\")", "s(\"bd\").slice(4, \"0 1 2 3\").begin(0.1).end(0.9)",
    // Multi-instrument bitmask spanning low (<32) and high (>=32) slots
     "stack(note(\"60\").s(\"h0\"), note(\"62\").s(\"h32\")).param(\"c0\", saw).param(\"c1\", 0.7).gain(0.5)",
    // Nested override of OnsetParam & FollowParam
     "note(\"60\").s(\"h0\").param(\"c0\", 0.2).param(\"c0\", 0.8).param(\"c1\", 0.3).param(\"c1\", 0.9)",
  ]
  for text in cases {
    let _ = collect_and_verify_parity(text, catalog, inst_params, lo, hi)
  }
}

///|
test "Issue #755: single-pass control cursor visits stay within bound for 0, 1, and 32 params" {
  let lo = @time.Rational(0L, 1L)
  let hi = @time.Rational(2L, 45L)

  // 0-param instrument
  let (cat0, p0) = host_catalog(1, 0)
  let (_, adm0, vis0, leg0) = collect_and_verify_parity(
    "note(\"60\").s(\"h0\").gain(0.5).lpf(800)", cat0, p0, lo, hi,
  )
  assert_true(vis0 <= adm0)
  assert_true(vis0 < leg0)

  // 1-param instrument
  let (cat1, p1) = host_catalog(1, 1)
  let (_, adm1, vis1, leg1) = collect_and_verify_parity(
    "note(\"60\").s(\"h0\").param(\"c0\", saw)", cat1, p1, lo, hi,
  )
  assert_true(vis1 <= adm1)
  assert_true(vis1 < leg1)

  // Issue #755 repro: 16 host instruments x 32 controls in one stack + 3 .param("cN", saw)
  let (cat32, p32) = host_catalog(16, 32)
  let layers : Array[String] = []
  for i in 0..<16 {
    layers.push("note(\"60\").s(\"h\{i}\")")
  }
  let repro = "stack(\{layers.join(",")}).param(\"c0\", saw).param(\"c1\", saw).param(\"c2\", saw)"
  let (onsets32, adm32, vis32, leg32) = collect_and_verify_parity(
    repro, cat32, p32, lo, hi,
  )
  assert_eq(onsets32, 16)
  assert_eq(leg32, 2688)
  assert_eq(vis32, 96)
  assert_eq(adm32, 384)
  assert_true(vis32 <= adm32)

  // Verify visits do NOT grow when declared params grow from 3 to 32 on the same score
  let (cat3, p3) = host_catalog(16, 3)
  let (_, adm3, vis3, _) = collect_and_verify_parity(repro, cat3, p3, lo, hi)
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

///|
fn build_pool_keys(
  catalog : @palette.Catalog,
  inst_params : Array[Array[@control.Control]],
) -> FixedArray[ReadOnlyArray[@control.Control]] {
  let mut max_pool = pool_count - 1
  for idx in 0..<inst_params.length() {
    match catalog.find("h\{idx}") {
      Some(sound) => {
        let p = sound.pool()
        if p > max_pool {
          max_pool = p
        }
      }
      None => ()
    }
  }
  let keys = FixedArray::make(max_pool + 1, score_controls)
  for idx in 0..<inst_params.length() {
    match catalog.find("h\{idx}") {
      Some(sound) => {
        let p = sound.pool()
        let merged : Array[@control.Control] = []
        for k in score_controls {
          merged.push(k)
        }
        for k in inst_params[idx] {
          if k.follows() {
            merged.push(k)
          }
        }
        keys[p] = ReadOnlyArray::from_array(merged)
      }
      None => ()
    }
  }
  keys
}

///|
fn verify_score_cost_invariants(
  text : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
  pool_keys~ : FixedArray[ReadOnlyArray[@control.Control]] = FixedArray::make(
    pool_count, score_controls,
  ),
  cycles~ : Int32 = 4,
  max_tightness_ratio~ : Double = 0.0,
  required_followed_keys~ : Array[@control.Control] = [],
) -> (Int32, Int32, Int32) raise {
  let score = finish_score(PlaybackInput::text(text, catalog~), keys=pool_keys)
  let q = @build.query_buffer()
  let bus_onset = @build.control_reader()
  let bus_follow = @build.control_reader()
  let binding = @read.follower()
  let schemas = FixedArray::makei(pool_keys.length(), p => {
    @read.Schema(pool_keys[p])
  })
  let mut max_slots = score_controls.length()
  for s in schemas {
    if s.length() > max_slots {
      max_slots = s.length()
    }
  }
  let onset_controls = @read.Controls(slots=max_slots)
  let follow_controls = @read.Controls()
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000.0),
  )
  let members = @build.ScoreTables(score.words).member_count()
  let mut max_onset_visits = 0
  let mut max_depth = 0
  let mut total_follow_samples = 0
  let mut rows_checked = 0
  let req_len = required_followed_keys.length()
  let req_seen = FixedArray::make(req_len, false)
  let req_min = FixedArray::make(req_len, 0.0)
  let req_max = FixedArray::make(req_len, 0.0)
  // Tile [0, cycles) using the exact calibrated_window() span (2/45 cycle) so
  // each block window is checked against the per-block score.cost.reads bound
  // and `clock` advances to each window's playback sample before sampling.
  let windows = (cycles * 45 + 1) / 2
  for w in 0..<windows {
    let lo = @time.Rational((w * 2).to_int64(), 45L)
    let hi = @time.Rational(((w + 1) * 2).to_int64(), 45L)
    let target_sample = clock.sample_at(@meter.reachable(lo).unwrap())
    if target_sample > clock.sample() {
      let delta = (target_sample - clock.sample())
        .to_int()
        .reinterpret_as_uint()
      assert_true(clock.advance(delta) is Completed)
    }
    assert_eq(clock.sample(), target_sample)
    if w > 0 {
      assert_true(clock.sample() > 0L)
    }
    let onset_before = @build.control_visits(bus_onset)
    for index in 0..<members {
      query_window(q, score, 0, index, lo, hi)
      let depth = @build.deepest_visit(q)
      if depth > max_depth {
        max_depth = depth
      }
      assert_true(
        depth <= score.cost.depth,
        msg="depth \{depth} > admitted \{score.cost.depth} at window \{w} in: \{text}",
      )
      for i in 0..<@build.note_count(q) {
        rows_checked += 1
        let sound = catalog.sound_at(@read.sound(q, i))
        let pool = sound.pool()
        let schema = schemas[pool]
        onset_controls.read_onset(bus_onset, q, i, schema~)
        let keys = pool_keys[pool]
        @read.follow_note(binding, q, i, keys, schema~)
        for r_idx in 0..<req_len {
          let rk = required_followed_keys[r_idx]
          assert_true(
            @read.follows(binding, rk),
            msg="required key #\{r_idx} not followed at window \{w} row \{i} in: \{text}",
          )
        }
        let follow_before = @build.control_visits(bus_follow)
        if follow_controls.read_follow(binding, bus_follow, clock.tick()) {
          for k in keys {
            if @read.follows(binding, k) {
              let sampled = follow_controls[k]
              total_follow_samples += 1
              if req_len > 0 && !sampled.is_absent() {
                let v = sampled.unwrap_or(0.0)
                for r_idx in 0..<req_len {
                  if required_followed_keys[r_idx] == k {
                    if !req_seen[r_idx] {
                      req_seen[r_idx] = true
                      req_min[r_idx] = v
                      req_max[r_idx] = v
                    } else {
                      if v < req_min[r_idx] {
                        req_min[r_idx] = v
                      }
                      if v > req_max[r_idx] {
                        req_max[r_idx] = v
                      }
                    }
                  }
                }
              }
            }
          }
        }
        let follow_delta = @build.control_visits(bus_follow) - follow_before
        let work = @read.follower_reads(binding)
        let maximum = @read.most_follower_reads(score.program, pool)
        assert_true(
          follow_delta <= work,
          msg="follow visits \{follow_delta} > follower_reads \{work} at window \{w} row \{i} in: \{text}",
        )
        assert_true(
          work <= maximum,
          msg="follower_reads \{work} > most_follower_reads \{maximum} (pool \{pool}) at window \{w} row \{i} in: \{text}",
        )
      }
    }
    let window_onset_visits = @build.control_visits(bus_onset) - onset_before
    if window_onset_visits > max_onset_visits {
      max_onset_visits = window_onset_visits
    }
    assert_true(
      window_onset_visits <= score.cost.reads,
      msg="onset visits \{window_onset_visits} > admitted \{score.cost.reads} at window \{w} in: \{text}",
    )
  }
  if req_len > 0 {
    assert_true(rows_checked > 0)
    for r_idx in 0..<req_len {
      assert_true(
        req_seen[r_idx],
        msg="required followed key #\{r_idx} never produced a non-absent sample",
      )
      assert_true(
        req_max[r_idx] > req_min[r_idx],
        msg="required followed key #\{r_idx} did not vary across \{cycles} cycles (min=\{req_min[r_idx]}, max=\{req_max[r_idx]})",
      )
    }
  }
  if max_tightness_ratio > 0.0 && max_onset_visits > 0 {
    assert_true(
      score.cost.reads.to_double() <=
      max_tightness_ratio * max_onset_visits.to_double(),
      msg="admitted reads \{score.cost.reads} too loose vs max onset visits \{max_onset_visits} (ratio > \{max_tightness_ratio}) in: \{text}",
    )
  }
  (score.cost.reads, max_onset_visits, total_follow_samples)
}

///|
test "Layer 1: exhaustive operator and nested control matrix satisfies cost soundness" {
  let cases : Array[String] = [
    "note(\"c4 e4 g4 b4\")", "stack(note(\"c4 e4\"), note(\"g4 b4\"))", "note(\"c4 e4 g4\").fast(2)",
    "note(\"c4 e4 g4\").slow(2)", "note(\"c4 e4 g4 b4\").rev()", "note(\"c4 e4\").ply(3)",
    "note(\"c4 e4 g4 b4\").iter(4)", "note(\"c4 e4 g4 b4\").every(2, fast(2))", "note(\"c4 e4 g4 b4\").jux(rev())",
    "note(\"c4 e4 g4 b4\").scramble(4)", "note(\"c4 e4 g4\").off(1/8, gain(0.5))",
    "s(\"bd sd hh cp\").slice(4, \"0 1 2 3\")", "note(\"c4 e4 g4 b4\").struct(\"t(3,8)\")",
    "s(\"bd sd hh cp\").slice(4, \"0 1 2 3\").struct(\"t ~ t -\")", "s(\"bd(5,8)\")",
    "note(\"c4 e4 g4\").lpf(sine.range(400, 2400).slow(2)).gain(tri.range(0.3, 0.9)).pan(saw.range(0.1, 0.9))",
    "note(\"c4 e4\").gain(0.8).lpf(1200).pan(0.3).room(0.4).delay(0.25).attack(0.02).release(0.3).hold(0.1)",
    "stack(note(\"c4 e4\").lpf(sine.range(300, 3000)), note(\"g3 b3\").pan(tri.range(0.2, 0.8))).every(2, fast(2))",
  ]
  for text in cases {
    ignore(verify_score_cost_invariants(text, cycles=4))
  }
}

///|
test "Layer 1 tightness: Issue #755 multi-param score stays within 4x of actual onset visits" {
  let (catalog, inst_params) = host_catalog(16, 32)
  let pool_keys = build_pool_keys(catalog, inst_params)
  let layers : Array[String] = []
  for i in 0..<16 {
    layers.push("note(\"60\").s(\"h\{i}\")")
  }
  let repro = "stack(\{layers.join(",")}).param(\"c0\", saw).param(\"c1\", saw).param(\"c2\", saw)"
  let (admitted, max_visits, follow_samples) = verify_score_cost_invariants(
    repro,
    catalog~,
    pool_keys~,
    cycles=4,
    max_tightness_ratio=4.0,
  )
  assert_true(max_visits > 0)
  assert_true(admitted >= max_visits)
  assert_true(follow_samples > 0)
}

///|
test "Layer 2: multi-bank differential oracle across cycles 0..8 and 0/3/32/65 params" {
  // Baseline with 0 custom params
  let (cat0, params0) = host_catalog(2, 0)
  let keys0 = build_pool_keys(cat0, params0)
  let base_text =
    #|stack(note("c4 e4").s("h0").gain(sine.range(0.3, 0.9)), note("g3 b3").s("h1").lpf(tri.range(400, 2400)))
  ignore(
    verify_score_cost_invariants(
      base_text,
      catalog=cat0,
      pool_keys=keys0,
      cycles=8,
    ),
  )

  // Same multi-bank score with 3, 32, and 65 declared params per instrument:
  // onset visits must remain invariant as declared param count grows.
  let param_text =
    #|stack(
    #|  note("c4 e4 g4").s("h0").param("c0", sine.range(0.1, 0.9)).param("c1", 0.4).param("c2", tri.range(0.2, 0.8)),
    #|  note("g3 b3 d4").s("h1").param("c0", saw.range(0.1, 0.9)).param("c1", 0.6).param("c2", sine.range(0.3, 0.7))
    #|)
  let counts : Array[Int32] = [3, 32, 65]
  let mut ref_visits = -1
  for count in counts {
    let (cat, params) = host_catalog(2, count)
    let keys = build_pool_keys(cat, params)
    let (_, visits, follow_samples) = verify_score_cost_invariants(
      param_text,
      catalog=cat,
      pool_keys=keys,
      cycles=8,
    )
    assert_true(follow_samples > 0)
    if ref_visits < 0 {
      ref_visits = visits
    } else {
      assert_eq(
        visits,
        ref_visits,
        msg="onset visits drifted at param count \{count}: \{visits} != \{ref_visits}",
      )
    }
  }

  // Multi-parameter instrument with 12 simultaneous LFO follows (c0, c2, ..., c22):
  // verify every row follows all 12 keys AND every LFO varies across the 8 cycles.
  let (cat_lfo, params_lfo) = host_catalog(1, 32)
  let keys_lfo = build_pool_keys(cat_lfo, params_lfo)
  let required_12 : Array[@control.Control] = []
  for idx in 0..<12 {
    required_12.push(params_lfo[0][idx * 2])
  }
  let lfo12_text =
    #|note("c4 e4").s("h0")
    #|.param("c0", sine.range(0.1, 0.9))
    #|.param("c2", tri.range(0.1, 0.9))
    #|.param("c4", saw.range(0.1, 0.9))
    #|.param("c6", sine.range(0.2, 0.8).slow(2))
    #|.param("c8", tri.range(0.2, 0.8).slow(3))
    #|.param("c10", saw.range(0.2, 0.8).fast(2))
    #|.param("c12", sine.range(0.0, 1.0))
    #|.param("c14", tri.range(0.0, 1.0))
    #|.param("c16", saw.range(0.0, 1.0))
    #|.param("c18", sine.range(0.3, 0.7))
    #|.param("c20", tri.range(0.3, 0.7))
    #|.param("c22", saw.range(0.3, 0.7))
  let (_, _, follow_samples) = verify_score_cost_invariants(
    lfo12_text,
    catalog=cat_lfo,
    pool_keys=keys_lfo,
    cycles=8,
    required_followed_keys=required_12,
  )
  assert_true(follow_samples >= 12 * 180)
  // Its cost grows with the route and the controls together, not with their product.
  let lfo12_score = finish_score(
    PlaybackInput::text(lfo12_text, catalog=cat_lfo),
    keys=keys_lfo,
  )
  let h0_pool = cat_lfo.find("h0").unwrap().pool()
  let lfo12_max = @read.most_follower_reads(lfo12_score.program, h0_pool)
  assert_true(
    lfo12_max <= 30,
    msg="12-LFO most_follower_reads \{lfo12_max} expected <= 30",
  )

  // 20 simultaneous LFO follows (c0, c2, ..., c38) comfortably inside READ_LIMIT.
  let (cat_lfo20, params_lfo20) = host_catalog(1, 40)
  let keys_lfo20 = build_pool_keys(cat_lfo20, params_lfo20)
  let required_20 : Array[@control.Control] = []
  let lfo20_parts : Array[String] = ["note(\"c4 e4\").s(\"h0\")"]
  for idx in 0..<20 {
    let p_idx = idx * 2
    required_20.push(params_lfo20[0][p_idx])
    let wave = match idx % 3 {
      0 => "sine"
      1 => "tri"
      _ => "saw"
    }
    lfo20_parts.push(".param(\"c\{p_idx}\", \{wave}.range(0.1, 0.9))")
  }
  let lfo20_text = lfo20_parts.join("")
  let (_, _, follow_samples_20) = verify_score_cost_invariants(
    lfo20_text,
    catalog=cat_lfo20,
    pool_keys=keys_lfo20,
    cycles=4,
    required_followed_keys=required_20,
  )
  assert_true(follow_samples_20 >= 20 * 90)
  let lfo20_score = finish_score(
    PlaybackInput::text(lfo20_text, catalog=cat_lfo20),
    keys=keys_lfo20,
  )
  let h0_pool20 = cat_lfo20.find("h0").unwrap().pool()
  let lfo20_max = @read.most_follower_reads(lfo20_score.program, h0_pool20)
  assert_true(
    lfo20_max <= 45,
    msg="20-LFO most_follower_reads \{lfo20_max} expected <= 45",
  )
}

///|
priv struct SplitMix64 {
  mut state : UInt64
}

///|
fn SplitMix64::next(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
fn SplitMix64::range(self : SplitMix64, n : Int32) -> Int32 {
  (self.next() % n.to_uint64()).to_int()
}

///|
fn gen_fuzz_expr(rng : SplitMix64, depth : Int32) -> String {
  if depth <= 0 {
    match rng.range(5) {
      0 => "note(\"c4 e4\")"
      1 => "note(\"g3 b3 d4\")"
      2 => "s(\"bd sd hh\")"
      3 => "note(\"c4 e4\").s(\"h0\").param(\"c0\", saw.range(0.1, 0.9))"
      _ =>
        "note(\"g3 b3\").s(\"h0\").param(\"c2\", sine.range(0.2, 0.8)).param(\"c1\", 0.5)"
    }
  } else {
    match rng.range(12) {
      0 => {
        let a = gen_fuzz_expr(rng, depth - 1)
        let b = gen_fuzz_expr(rng, depth - 1)
        "stack(\{a}, \{b})"
      }
      1 => "(\{gen_fuzz_expr(rng, depth - 1)}).fast(2)"
      2 => "(\{gen_fuzz_expr(rng, depth - 1)}).slow(2)"
      3 => "(\{gen_fuzz_expr(rng, depth - 1)}).rev()"
      4 => "(\{gen_fuzz_expr(rng, depth - 1)}).ply(2)"
      5 => "(\{gen_fuzz_expr(rng, depth - 1)}).every(2, fast(2))"
      6 => "(\{gen_fuzz_expr(rng, depth - 1)}).jux(rev())"
      7 => "(\{gen_fuzz_expr(rng, depth - 1)}).gain(sine.range(0.2, 0.9))"
      8 =>
        "(\{gen_fuzz_expr(rng, depth - 1)}).lpf(tri.range(400, 3200).slow(2))"
      9 => "(\{gen_fuzz_expr(rng, depth - 1)}).echo(0.3)"
      10 => "(\{gen_fuzz_expr(rng, depth - 1)}).jux(echo(0.2))"
      _ => "(\{gen_fuzz_expr(rng, depth - 1)}).pan(saw.range(0.1, 0.9))"
    }
  }
}

///|
test "Layer 3: deterministic SplitMix64 AST fuzzer enforces cost soundness" {
  let (catalog, inst_params) = host_catalog(1, 8)
  let catalog = catalog.add_effect(with_effects.effects()[0])
  let pool_keys = build_pool_keys(catalog, inst_params)
  let rng : SplitMix64 = { state: 0x517cc1b727220a95UL, }
  let mut verified = 0
  let mut rejected = 0
  for i in 0..<160 {
    let depth = 1 + i % 3
    let expr = gen_fuzz_expr(rng, depth)
    let result = try {
      ignore(verify_score_cost_invariants(expr, catalog~, pool_keys~, cycles=1))
      Ok(true)
    } catch {
      OverLimit(_) => Ok(false)
      e => Err(e)
    }
    match result {
      Ok(true) => verified += 1
      Ok(false) => rejected += 1
      Err(e) => fail("unexpected failure on fuzz expr #\{i} (\{expr}): \{e}")
    }
  }
  assert_eq(verified + rejected, 160)
  assert_true(
    verified >= 150,
    msg="too many fuzzer rejections: \{rejected}/160",
  )
}

///|
test "Layer 4: real-writer per-operator oracle bounds visits, notes made, depth, and reads" {
  let q = @build.query_buffer()
  let reader = @build.control_reader()
  let controls = @read.Controls()
  let cases = [
    "silence()", "note(\"60\")", "note(\"[60,64,67]\")", "note(\"60 64 ~\")", "note(\"60@1 64@3\")",
    "stack(note(\"60\"), note(\"64\"))", "note(\"60(3,5)\")", "note(\"60 64\").fast(3)",
    "note(\"60 64\").slow(2)", "note(\"60 64\").rev()", "note(\"60 64\").degradeBy(0.5)",
    "note(\"60\").every(2, fast(2))", "note(\"60 64\").jux(rev())", "note(\"60 64 67\").iter(3)",
    "note(\"60 64\").ply(3)", "note(\"60 64 67\").scramble(4)", "note(\"60 64\").late(1/3)",
    "s(\"bd\").slice(4, \"0 1 2 3\")", "note(\"60 64 67\").struct(\"t ~ t -\")",
    "s(\"bd\").slice(4, \"0 1 2 3\").struct(\"t*4\")", "note(\"60 64\").s(\"epiano bass\")",
    "let a = note(\"60 64\"); stack(a, a.rev())", "note(\"60\").gain(0.5)", "note(\"60\").gain(saw.slow(2))",
    "note(\"60\").gain(\"0.25 0.75 ~\")", "note(\"60\").gain(\"0.25@1 0.75@3\")",
    "note(\"60\").gain(\"0.25, 0.75\")", "note(\"60\").gain(\"0.5(3,5)\")", "note(\"60\").gain(saw.fast(2)).rev()",
    "note(\"60 64\").echo(0.3)", "note(\"60*32\").echo(0.3).jux(rev()).jux(rev()).jux(rev())",
    "note(\"60 64\").jux(fast(2).echo(0.3))", "note(\"60 64\").echo(0.3).every(2, jux(rev()))",
    "note(\"60 64\").every(2, gain(sine))", "note(\"60 64\").every(2, gain(sine)).every(3, jux(rev()))",
    "s(\"bd\").jux(rev()).slice(4, \"0 1\").jux(rev()).ply(3)",
  ]
  let catalog = @palette.Catalog::standard().add_effect(
    with_effects.effects()[0],
  )
  for text in cases {
    let score = finish_score(PlaybackInput::text(text, catalog~))
    let members = @build.ScoreTables(score.words).member_count()
    for w in 0..<45 {
      let lo = @time.Rational((w * 2).to_int64(), 45L)
      let hi = @time.Rational(((w + 1) * 2).to_int64(), 45L)
      let mut node_visits = 0
      let mut note_visits = 0
      let mut notes_made = 0
      let mut deepest = 0
      let visits_before = @build.control_visits(reader)
      for idx in 0..<members {
        query_window(q, score, 0, idx, lo, hi)
        node_visits += @build.node_visits(q)
        note_visits += @build.note_visits(q)
        notes_made += @build.notes_made(q)
        deepest = deepest.max(@build.deepest_visit(q))
        for i in 0..<@build.note_count(q) {
          controls.read_onset(reader, q, i)
        }
      }
      let reads = @build.control_visits(reader) - visits_before
      assert_true(
        node_visits <= score.cost.node_visits,
        msg="\{text}: node_visits \{node_visits} > \{score.cost.node_visits}",
      )
      assert_true(
        note_visits <= score.cost.note_visits,
        msg="\{text}: note_visits \{note_visits} > \{score.cost.note_visits}",
      )
      assert_true(
        notes_made <= score.cost.notes_made,
        msg="\{text}: notes_made \{notes_made} > \{score.cost.notes_made}",
      )
      assert_true(
        deepest <= score.cost.depth,
        msg="\{text}: depth \{deepest} > \{score.cost.depth}",
      )
      assert_true(
        reads <= score.cost.reads,
        msg="\{text}: reads \{reads} > \{score.cost.reads}",
      )
    }
  }
}

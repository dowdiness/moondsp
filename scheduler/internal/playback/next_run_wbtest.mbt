///|
fn run_notes(run : PlaybackRun?, begin : Int32, end_ : Int32) -> Array[Int32] {
  match run {
    None => []
    Some(run) => {
      let arc = @pattern.TimeSpan(
        @time.Rational::from_int(begin),
        @time.Rational::from_int(end_),
      )
      let events = run
        .query(arc)
        .map(sourced => sourced.event())
        .filter(e => e.whole is Some(w) && arc.contains(w.begin))
      events.sort_by((a, b) => {
        a.whole.unwrap().begin.compare(b.whole.unwrap().begin)
      })
      events.map(e => pitch_of(e.value).unwrap().to_int())
    }
  }
}

///|
fn run_has_pending(run : PlaybackRun) -> Bool {
  run.count(loops=entry => entry.has_pending(), occurrences=entry => {
    entry.has_pending()
  }) >
  0
}

///|
fn finite_test_song(
  note : Int32,
  length : Int32,
  repeat~ : Bool = false,
) -> PlaybackSnapshot raise {
  let section = playback_section(
    "next-run-section",
    length,
    "body",
    material_snapshot("a", note, 3),
  )
  PlaybackSnapshot::song(
    playback_song([
      @song.SongPart::at(
        id=@identity.OccurrenceId::from_string("once"),
        start=@time.Rational::from_int(0),
        section~,
      ),
    ]),
    repeat~,
  )
}

///|
test "next_run handles idle, initial start, and pending replacement without PlaybackState" {
  let grid = test_grid()
  let t0 = @time.Rational::from_int(0)
  let t1 = @time.Rational::from_int(1)
  let t2 = @time.Rational::from_int(2)
  let t3 = @time.Rational::from_int(3)
  let t4 = @time.Rational::from_int(4)
  // Idle with nothing pending stays None.
  assert_true(next_run(None, None, t0, grid) is None)
  // Starting from None produces a running playback.
  let s0 = score([material("a", 60, 3)])
  let r0 = next_run(None, Some(s0), t0, grid).unwrap()
  assert_eq(run_notes(Some(r0), 0, 3), [60, 61])
  assert_false(run_has_pending(r0))
  // Replacing before the boundary reserves the boundary without mutating r0.
  let s1 = score([material("a", 70, 3)])
  let r1 = next_run(Some(r0), Some(s1), t1, grid).unwrap()
  assert_eq(run_notes(Some(r0), 0, 6), [60, 61, 60, 61])
  assert_false(run_has_pending(r0))
  assert_true(run_has_pending(r1))
  assert_eq(run_notes(Some(r1), 1, 5), [61, 70, 71])
  // A second replacement before the boundary updates the reservation without postponing it.
  let s2 = score([material("a", 80, 3)])
  let r2 = next_run(Some(r1), Some(s2), t2, grid).unwrap()
  assert_eq(run_notes(Some(r1), 1, 5), [61, 70, 71])
  assert_eq(run_notes(Some(r2), 2, 4), [80])
  // Settling with pending = None advances r2 past its boundary without mutating r2.
  let r3 = next_run(Some(r2), None, t3, grid).unwrap()
  assert_true(run_has_pending(r2))
  assert_false(run_has_pending(r3))
  assert_eq(run_notes(Some(r3), 3, 6), [80, 81])
  // A boundary exactly at admission is eligible immediately.
  let s3 = score([material("a", 90, 3)])
  let r4 = next_run(Some(r3), Some(s3), t3, grid).unwrap()
  assert_eq(run_notes(Some(r4), 3, 4), [90])
  assert_false(run_has_pending(r4))
  // Period change aligns the new cycle to the reserved boundary on the grid.
  let s4 = score([material("a", 50, 4)])
  let r5 = next_run(Some(r0), Some(s4), t1, grid).unwrap()
  assert_eq(run_notes(Some(r5), 1, 8), [61, 50, 51, 50])
  let r6 = next_run(Some(r5), None, t4, grid).unwrap()
  assert_false(run_has_pending(r6))
  assert_eq(run_notes(Some(r6), 4, 8), [51, 50])
}

///|
test "next_run settles finite and repeating songs without mutating input" {
  let grid = test_grid()
  let finite = finite_test_song(60, 4)
  let r0 = next_run(None, Some(finite), @time.Rational::from_int(0), grid).unwrap()
  assert_false(r0.ended())
  // Settling past the finite end marks the new run ended, leaving r0 unmutated.
  let ended = next_run(Some(r0), None, @time.Rational::from_int(4), grid).unwrap()
  assert_true(ended.ended())
  assert_false(r0.ended())
  assert_eq(run_notes(Some(r0), 0, 4), [60, 61, 60])
  // Repeating song crosses a repetition boundary without mutating the prior run.
  let repeating = finite_test_song(60, 4, repeat=true)
  let rep0 = next_run(None, Some(repeating), @time.Rational::from_int(0), grid).unwrap()
  let rep_edit = next_run(
    Some(rep0),
    Some(finite_test_song(70, 4, repeat=true)),
    @time.Rational::from_int(1),
    grid,
  ).unwrap()
  assert_true(run_has_pending(rep_edit))
  let rep_next_cycle = next_run(
    Some(rep_edit),
    None,
    @time.Rational::from_int(5),
    grid,
  ).unwrap()
  assert_true(run_has_pending(rep_edit))
  assert_false(run_has_pending(rep_next_cycle))
  assert_false(rep_next_cycle.ended())
  assert_eq(run_notes(Some(rep_next_cycle), 4, 8), [70, 71, 70])
}

///|
test "prepare_acceptance leaves live state untouched and install_acceptance clears queued pending" {
  let grid = test_grid()
  let state = PlaybackState(grid~)
  state.queue(score([material("a", 60, 3)]))
  state.commit_pending(0L, 1L)
  // Queue a pending snapshot that should not be disturbed by prepare_acceptance.
  state.queue(score([material("a", 70, 3)]))
  assert_true(state.has_pending())
  // Rejected acceptance leaves progress, pending, and queries intact.
  let rejected = state.prepare_acceptance(
    score([material("a", 80, 3), material("b", 90, 4)]),
    @time.Rational::from_int(1),
    material_limit=1,
  )
  assert_true(rejected is None)
  assert_true(state.has_pending())
  assert_eq(notes(state, 0, 3), [60, 61])
  // Accepted preparation also leaves live state untouched until installed.
  let accepted = state
    .prepare_acceptance(
      score([material("a", 80, 3)]),
      @time.Rational::from_int(1),
      material_limit=1,
    )
    .unwrap()
  assert_eq(notes(state, 0, 6), [60, 61, 60, 61])
  // Installing replaces progress and clears the previously queued pending slot.
  state.install_acceptance(accepted)
  assert_eq(notes(state, 1, 5), [61, 80, 81])
  assert_true(state.pending is None)
}

///|
fn step_snapshot(
  kind : Int32,
  note_a : Int32,
  period_a : Int32,
  include_b : Bool,
) -> PlaybackSnapshot raise {
  match kind {
    0 => {
      let parts = [material("a", 60 + note_a, period_a)]
      if include_b {
        parts.push(material("b", 80 + note_a, 2))
      }
      score(parts)
    }
    1 => finite_test_song(60 + note_a, 6, repeat=false)
    _ => finite_test_song(60 + note_a, 6, repeat=true)
  }
}

///|
test "prop: next_run is pure and deterministic without mutating running" {
  let grid = test_grid()
  let gen_step = @cqc.int_range(0, 2, inclusive=false).flat_map(kind => {
    @cqc.int_range(0, 5, inclusive=false).flat_map(note_a => {
      @cqc.int_range(1, 4, inclusive=false).flat_map(period_a => {
        @cqc.int_range(0, 1, inclusive=false).flat_map(b => {
          @cqc.int_range(0, 8, inclusive=false).flat_map(dt => {
            @cqc.int_range(0, 1, inclusive=false).map(has_snap => {
              (kind, note_a, period_a, b == 1, dt, has_snap == 1)
            })
          })
        })
      })
    })
  })
  let gen = @cqc.int_range(1, 6, inclusive=false).flat_map(n => {
    gen_step.array_with_size(n)
  })
  @qc.quick_check(
    @qc.forall(gen, steps => {
      try {
        let mut running : PlaybackRun? = None
        let mut now_q = 0
        for step in steps {
          let (kind, note_a, period_a, include_b, dt, has_snap) = step
          now_q += dt
          let now = @time.Rational(now_q.to_int64(), 2L)
          let pending : PlaybackSnapshot? = if has_snap {
            Some(step_snapshot(kind, note_a, period_a, include_b))
          } else {
            None
          }
          let window_end = now_q / 2 + 8
          let before_notes = run_notes(running, 0, window_end)
          let before_ended = running.map(r => r.ended())
          let before_count = running.map(r => r.entry_count())
          let before_pending = running.map(r => run_has_pending(r))
          let out1 = next_run(running, pending, now, grid)
          let out2 = next_run(running, pending, now, grid)
          // Input running must not be mutated.
          guard run_notes(running, 0, window_end) == before_notes else {
            return false
          }
          guard running.map(r => r.ended()) == before_ended else {
            return false
          }
          guard running.map(r => r.entry_count()) == before_count else {
            return false
          }
          guard running.map(r => run_has_pending(r)) == before_pending else {
            return false
          }
          // Determinism: two calls with identical inputs agree.
          guard run_notes(out1, 0, window_end) == run_notes(out2, 0, window_end) else {
            return false
          }
          guard out1.map(r => r.ended()) == out2.map(r => r.ended()) else {
            return false
          }
          guard out1.map(r => r.entry_count()) == out2.map(r => r.entry_count()) else {
            return false
          }
          // Settling with pending = None is idempotent at the same now.
          let settled1 = next_run(out1, None, now, grid)
          let settled2 = next_run(settled1, None, now, grid)
          guard run_notes(settled1, 0, window_end) ==
            run_notes(settled2, 0, window_end) else {
            return false
          }
          guard settled1.map(r => r.ended()) == settled2.map(r => r.ended()) else {
            return false
          }
          running = out1
        }
        true
      } catch {
        _ => false
      }
    }),
    max_success=200,
  )
}

///|
test "prop: folding next_run matches PlaybackState::commit_pending and sounding_at" {
  let grid = test_grid()
  let gen_step = @cqc.int_range(0, 2, inclusive=false).flat_map(kind => {
    @cqc.int_range(0, 5, inclusive=false).flat_map(note_a => {
      @cqc.int_range(1, 4, inclusive=false).flat_map(period_a => {
        @cqc.int_range(0, 1, inclusive=false).flat_map(b => {
          @cqc.int_range(0, 8, inclusive=false).flat_map(dt => {
            @cqc.int_range(0, 1, inclusive=false).map(has_snap => {
              (kind, note_a, period_a, b == 1, dt, has_snap == 1)
            })
          })
        })
      })
    })
  })
  let gen = @cqc.int_range(1, 8, inclusive=false).flat_map(n => {
    gen_step.array_with_size(n)
  })
  @qc.quick_check(
    @qc.forall(gen, steps => {
      try {
        let state = PlaybackState(grid~)
        let mut pure_run : PlaybackRun? = None
        let mut now_q = 0
        for step in steps {
          let (kind, note_a, period_a, include_b, dt, has_snap) = step
          now_q += dt
          let now = @time.Rational(now_q.to_int64(), 2L)
          let pending : PlaybackSnapshot? = if has_snap {
            let snap = step_snapshot(kind, note_a, period_a, include_b)
            state.queue(snap)
            Some(snap)
          } else {
            None
          }
          pure_run = next_run(pure_run, pending, now, grid)
          let sounding = state.sounding_at(now.num, now.den)
          let pure_sounding : PlaybackRun? = match pure_run {
            Some(run) if !run.ended() => Some(run)
            _ => None
          }
          guard (sounding is None) == (pure_sounding is None) else {
            return false
          }
          let begin = now_q / 2
          let end_ = begin + 8
          guard run_notes(sounding, begin, end_) ==
            run_notes(pure_sounding, begin, end_) else {
            return false
          }
          guard state.progress.run().map(r => r.entry_count()) ==
            pure_run.map(r => r.entry_count()) else {
            return false
          }
        }
        true
      } catch {
        _ => false
      }
    }),
    max_success=200,
  )
}

///|
test "prop: prepare_acceptance enforces material_limit without mutating state and matches next_run on install" {
  let grid = test_grid()
  let gen = @cqc.int_range(0, 1, inclusive=false).flat_map(has_initial => {
    @cqc.int_range(1, 4, inclusive=false).flat_map(period1 => {
      @cqc.int_range(1, 4, inclusive=false).flat_map(period2 => {
        @cqc.int_range(0, 1, inclusive=false).flat_map(b1 => {
          @cqc.int_range(0, 1, inclusive=false).flat_map(b2 => {
            @cqc.int_range(0, 12, inclusive=false).flat_map(now_q => {
              @cqc.int_range(0, 4, inclusive=false).map(limit => {
                (
                  has_initial == 1,
                  period1,
                  period2,
                  b1 == 1,
                  b2 == 1,
                  now_q,
                  limit,
                )
              })
            })
          })
        })
      })
    })
  })
  @qc.quick_check(
    @qc.forall(gen, values => {
      let (has_initial, period1, period2, b1, b2, now_q, limit) = values
      try {
        let state = PlaybackState(grid~)
        let mut pure_run : PlaybackRun? = None
        if has_initial {
          let init_snap = step_snapshot(0, 0, period1, b1)
          state.queue(init_snap)
          state.commit_pending(0L, 1L)
          pure_run = next_run(
            None,
            Some(init_snap),
            @time.Rational::from_int(0),
            grid,
          )
        }
        let proposed_snap = step_snapshot(0, 3, period2, b2)
        let now = @time.Rational(now_q.to_int64(), 2L)
        let window_end = now_q / 2 + 8
        let before_notes = notes(state, 0, window_end)
        let before_pending = state.has_pending()
        let expected = next_run(pure_run, Some(proposed_snap), now, grid).unwrap()
        let prepared = state.prepare_acceptance(
          proposed_snap,
          now,
          material_limit=limit,
        )
        // prepare_acceptance must not mutate state.
        guard notes(state, 0, window_end) == before_notes else { return false }
        guard state.has_pending() == before_pending else { return false }
        let within_limit = expected.entry_count() <= limit
        match prepared {
          None => !within_limit
          Some(accepted) => {
            guard within_limit else { return false }
            state.install_acceptance(accepted)
            let begin = now_q / 2
            let sounding = state.sounding_at(now.num, now.den)
            let expected_sounding : PlaybackRun? = if expected.ended() {
              None
            } else {
              Some(expected)
            }
            guard (sounding is None) == (expected_sounding is None) else {
              return false
            }
            run_notes(sounding, begin, window_end) ==
            run_notes(expected_sounding, begin, window_end)
          }
        }
      } catch {
        _ => false
      }
    }),
    max_success=200,
  )
}

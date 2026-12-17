///|
fn run_notes(
  run : PlaybackRun?,
  begin : Int32,
  end_ : Int32,
) -> Array[Int32] raise @pattern.QueryError {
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
    from=p => p,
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
  let t0 = @time.Rational::from_int(0)
  let t1 = @time.Rational::from_int(1)
  let t2 = @time.Rational::from_int(2)
  let t3 = @time.Rational::from_int(3)
  let t4 = @time.Rational::from_int(4)
  // Idle with nothing pending stays None.
  assert_true(next_run(None, None, t0) is None)
  // Starting from None produces a running playback.
  let s0 = score([material("a", 60, 3)])
  let r0 = next_run(None, Some(s0), t0).unwrap()
  assert_eq(run_notes(Some(r0), 0, 3), [60, 61])
  // Replacement changes future starts without mutating r0.
  let s1 = score([material("a", 70, 3)])
  let r1 = next_run(Some(r0), Some(s1), t1).unwrap()
  assert_eq(run_notes(Some(r0), 0, 6), [60, 61, 60, 61])
  assert_eq(run_notes(Some(r1), 1, 5), [71, 70, 71])
  // Each accepted replacement is immediately the comparison base.
  let s2 = score([material("a", 80, 3)])
  let r2 = next_run(Some(r1), Some(s2), t2).unwrap()
  assert_eq(run_notes(Some(r1), 1, 5), [71, 70, 71])
  assert_eq(run_notes(Some(r2), 2, 4), [80])
  // Settling with pending = None advances r2 past its boundary without mutating r2.
  let r3 = next_run(Some(r2), None, t3).unwrap()
  assert_eq(run_notes(Some(r3), 3, 6), [80, 81])
  // A boundary exactly at admission is eligible immediately.
  let s3 = score([material("a", 90, 3)])
  let r4 = next_run(Some(r3), Some(s3), t3).unwrap()
  assert_eq(run_notes(Some(r4), 3, 4), [90])
  // A period change keeps the run origin.
  let s4 = score([material("a", 50, 4)])
  let r5 = next_run(Some(r0), Some(s4), t1).unwrap()
  assert_eq(run_notes(Some(r5), 1, 8), [51, 50, 51])
  let r6 = next_run(Some(r5), None, t4).unwrap()
  assert_eq(run_notes(Some(r6), 4, 8), [50, 51])
}

///|
test "next_run settles finite and repeating songs without mutating input" {
  let finite = finite_test_song(60, 4)
  let r0 = next_run(None, Some(finite), @time.Rational::from_int(0)).unwrap()
  assert_false(r0.ended())
  // Settling past the finite end marks the new run ended, leaving r0 unmutated.
  let ended = next_run(Some(r0), None, @time.Rational::from_int(4)).unwrap()
  assert_true(ended.ended())
  assert_false(r0.ended())
  assert_eq(run_notes(Some(r0), 0, 4), [60, 61, 60])
  // Repeating song crosses a repetition boundary without mutating the prior run.
  let repeating = finite_test_song(60, 4, repeat=true)
  let rep0 = next_run(None, Some(repeating), @time.Rational::from_int(0)).unwrap()
  let rep_edit = next_run(
    Some(rep0),
    Some(finite_test_song(70, 4, repeat=true)),
    @time.Rational::from_int(1),
  ).unwrap()
  let rep_next_cycle = next_run(
    Some(rep_edit),
    None,
    @time.Rational::from_int(5),
  ).unwrap()
  assert_false(rep_next_cycle.ended())
  assert_eq(run_notes(Some(rep_next_cycle), 4, 8), [70, 71, 70])
}

///|
fn PlaybackState::commit_pending(
  self : PlaybackState,
  num : Int64,
  den : Int64,
) -> Unit {
  self.commit(self.preview(@time.Rational(num, den)))
}

///|
fn PlaybackState::sounding_at(
  self : PlaybackState,
  num : Int64,
  den : Int64,
) -> PlaybackRun? {
  self.commit_pending(num, den)
  match self.running {
    Some(run) if !run.ended() => self.running
    _ => None
  }
}

///|
test "preview preserves the current run and pending edit until commit" {
  let state = PlaybackState()
  state.accept(score([material("a", 60, 3)]), @time.Rational::from_int(0))
  state.queue(score([material("a", 70, 3)]))
  let proposal = state.preview(@time.Rational::from_int(1))
  assert_true(state.has_pending())
  assert_eq(notes(state, 0, 6), [60, 61, 60, 61])
  assert_eq(run_notes(proposal.run, 1, 5), [71, 70, 71])
  state.commit(proposal)
  assert_eq(notes(state, 1, 5), [71, 70, 71])
  assert_false(state.has_pending())
  state.queue(score([material("a", 90, 3)]))
  state.accept(score([material("a", 80, 3)]), @time.Rational::from_int(1))
  assert_eq(notes(state, 1, 5), [81, 80, 81])
  assert_false(state.has_pending())
}

///|
test "committing a block preserves edits queued during that block" {
  let state = PlaybackState()
  let now = @time.Rational::from_int(0)
  state.queue(score([material("a", 60, 3)]))
  let first = state.preview(now)
  state.queue(score([material("a", 70, 3)]))
  state.commit(first)
  assert_eq(notes(state, 0, 3), [60, 61])
  assert_true(state.has_pending())
  state.commit_pending(0L, 1L)
  assert_eq(notes(state, 0, 3), [70, 71])
  assert_false(state.has_pending())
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
        for (kind, note_a, period_a, include_b, dt, has_snap) in steps {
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
          let before_count = running.map(r => r.score.material_count())
          let out1 = next_run(running, pending, now)
          let out2 = next_run(running, pending, now)
          // Input running must not be mutated.
          guard run_notes(running, 0, window_end) == before_notes else {
            return false
          }
          guard running.map(r => r.ended()) == before_ended else {
            return false
          }
          guard running.map(r => r.score.material_count()) == before_count else {
            return false
          }
          // Determinism: two calls with identical inputs agree.
          guard run_notes(out1, 0, window_end) == run_notes(out2, 0, window_end) else {
            return false
          }
          guard out1.map(r => r.ended()) == out2.map(r => r.ended()) else {
            return false
          }
          guard out1.map(r => r.score.material_count()) ==
            out2.map(r => r.score.material_count()) else {
            return false
          }
          // Settling with pending = None is idempotent at the same now.
          let settled1 = next_run(out1, None, now)
          let settled2 = next_run(settled1, None, now)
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
test "prop: folding next_run matches preview and commit" {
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
        let state = PlaybackState()
        let mut pure_run : PlaybackRun? = None
        let mut now_q = 0
        for (kind, note_a, period_a, include_b, dt, has_snap) in steps {
          now_q += dt
          let now = @time.Rational(now_q.to_int64(), 2L)
          let pending : PlaybackSnapshot? = if has_snap {
            let snap = step_snapshot(kind, note_a, period_a, include_b)
            state.queue(snap)
            Some(snap)
          } else {
            None
          }
          pure_run = next_run(pure_run, pending, now)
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
          guard state.running.map(r => r.score.material_count()) ==
            pure_run.map(r => r.score.material_count()) else {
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

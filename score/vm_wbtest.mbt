///|
fn vm_test_sound(name : String) -> @palette.Sound {
  @palette.Catalog::standard().find(name[:]).unwrap_or(@palette.default_sound)
}

///|
fn span_cycles(start : Int32, end : Int32) -> @time.Span {
  @time.Span(@time.Rational::from_int(start), @time.Rational::from_int(end))
}

///|
fn vm_play(name : String, pitch~ : Double = 60.0) -> PatternExpr {
  PatternExpr(Play(@palette.Note(vm_test_sound(name), pitch~)))
}

///|
fn vm_seq(items : Array[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(Sequence(ReadOnlyArray::from_array(items))))
}

///|
fn vm_stack(items : Array[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(Stack(ReadOnlyArray::from_array(items))))
}

///|
fn vm_ts(num : Int64, den : Int64) -> @pattern.TimeScale raise {
  @pattern.TimeScale(@time.Rational(num, den))
}

///|
test "ScoreVM: SourceAnchors, Reference, and Song placement" {
  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let atom = @identity.SourceAtomId::SourceAtomId(epoch, 10L)
  let def_id = @identity.DefinitionId::DefinitionId(epoch, 40L)
  let ref_id = @identity.ReferenceId::ReferenceId(epoch, 50L)
  let bind_id = @identity.ReferenceBindingId::ReferenceBindingId(epoch, 60L)

  let chord = PatternExpr(
    Chord(@palette.default_sound, ReadOnlyArray::from_array([60, 64, 67])),
  )
  let ref_site = @identity.PatternNodeId::from_string("ref:lead:0")
  let ref_expr = PatternExpr(Reference(ref_site, chord, label=Some("lead")))
  let modulated = PatternExpr(
    Control(
      ref_expr,
      Common(Pan),
      Leaf(Signal(Sine, low=-1.0, high=1.0, rate=@pattern.TimeScale::unit())),
    ),
  )

  let anchors = SourceAnchors()
  anchors.attach_atom(chord, atom)
  anchors.attach_binding(
    ref_expr,
    ReferenceBinding(definition_id=def_id, reference=ref_id, binding=bind_id),
  )

  let prog = ScoreProgram::compile_expr(modulated, anchors~)
  let vm = ScoreVM()
  let events = vm.events(prog, during=span_cycles(0, 1))
  assert_eq(events.length(), 3)
  for ev in events {
    assert_eq(ev.atom, Some(atom))
    assert_eq(ev.references.length(), 1)
    assert_eq(ev.references[0].node_id, ref_site)
    assert_eq(ev.references[0].label, Some("lead"))
    assert_true(ev.references[0].binding is Some(_))
  }
  assert_eq(prog.buses.length(), 1)
  assert_true(prog.buses[0].shape is Sine)

  // Song placement (2 sections with rate, repeating)
  let sec_a = vm_play("bd")
  let sec_b = vm_seq([vm_play("sd"), vm_play("hh")])
  let song_prog = ScoreProgram::compile_song(
    [
      SongSection::from_expr(
        start=@time.Rational::zero(),
        end=@time.Rational::from_int(2),
        rate=vm_ts(1L, 1L),
        root=sec_a,
      ),
      SongSection::from_expr(
        start=@time.Rational::from_int(2),
        end=@time.Rational::from_int(4),
        rate=vm_ts(2L, 1L),
        root=sec_b,
      ),
    ],
    duration=@time.Rational::from_int(4),
    repeat=true,
  )
  let song_events = vm.events(song_prog, during=span_cycles(0, 6))
  // [0,2): 2 bd; [2,4): 2 cycles * rate 2 * 2 notes = 8 events; [4,6): repeated 2 bd => 12 events
  assert_eq(song_events.length(), 12)
  assert_eq(song_events[0].whole, span_cycles(0, 1))
  assert_eq(song_events[10].whole, span_cycles(4, 5))
  assert_eq(song_events[11].whole, span_cycles(5, 6))
}

///|
test "ScoreVM: compile-time budget verification and static_cost_per_cycle" {
  let mut expr = vm_play("bd")
  let p = @pattern.Probability(0.5)
  for i in 0..<=MAX_VM_DEGRADE_DEPTH {
    expr = PatternExpr(Combine(Degrade(expr, p, Some(i))))
  }
  let mut got_err : VmCompileError? = None
  ignore(ScoreProgram::compile_expr(expr)) catch {
    err => got_err = Some(err)
  }
  assert_eq(got_err, Some(DegradeDepthExceeded(MAX_VM_DEGRADE_DEPTH + 1)))

  let cost_expr = PatternExpr(
    Combine(
      Fast(
        vm_stack([vm_seq([vm_play("bd"), vm_play("sd")]), vm_play("hh")]),
        vm_ts(2L, 1L),
      ),
    ),
  )
  let prog = ScoreProgram::compile_expr(cost_expr)
  assert_eq(prog.static_cost_per_cycle, 6)
}

///|
test "ScoreVM: EventBuffer reports truncation instead of silently dropping events" {
  let seq = vm_seq([vm_play("bd"), vm_play("sd"), vm_play("hh"), vm_play("cp")])
  let prog = ScoreProgram::compile_expr(seq)
  let vm = ScoreVM()

  let small = EventBuffer(capacity=2)
  vm.query(prog, during=span_cycles(0, 1), into=small)
  assert_eq(small.length(), 2)
  assert_eq(small.capacity(), 2)
  assert_true(small.is_truncated())

  let enough = EventBuffer(capacity=8)
  vm.query(prog, during=span_cycles(0, 1), into=enough)
  assert_eq(enough.length(), 4)
  assert_false(enough.is_truncated())
}

///|
test "ScoreVM: multi-cycle query and high Fast stay within O(depth) stack" {
  let fast_seq = PatternExpr(
    Combine(
      Fast(
        vm_seq([vm_play("bd"), vm_play("sd"), vm_play("hh"), vm_play("cp")]),
        vm_ts(32L, 1L),
      ),
    ),
  )
  let prog = ScoreProgram::compile_expr(fast_seq)
  let vm = ScoreVM()
  let buf = EventBuffer(capacity=1024)
  vm.query(prog, during=span_cycles(0, 8), into=buf)
  assert_eq(buf.length(), 1024)
  assert_false(buf.is_truncated())

  let events = vm.events(prog, during=span_cycles(0, 8))
  assert_eq(events.length(), 1024)
}

///|
test "ScoreVM: DAG memoization, extended budgets, and worst-case static cost" {
  let mut shared = vm_play("bd")
  for _ in 0..<10 {
    let revd = PatternExpr(Combine(Reverse(shared)))
    shared = PatternExpr(
      Combine(Every(shared, revd, @time.CycleCount::CycleCount(2))),
    )
  }
  let dag_prog = ScoreProgram::compile_expr(shared)
  assert_true(dag_prog.instruction_count < 64)

  let sc128 = PatternExpr(
    Combine(
      Scramble(
        vm_play("bd"),
        @pattern.Scramble(128, probability=@pattern.Probability(0.5), seed=1),
      ),
    ),
  )
  let sc_prog = ScoreProgram::compile_expr(sc128)
  assert_eq(sc_prog.static_cost_per_cycle, 128)

  let mut deg9 = vm_play("bd")
  for i in 0..<9 {
    deg9 = PatternExpr(
      Combine(Degrade(deg9, @pattern.Probability(0.25), Some(i))),
    )
  }
  ignore(ScoreProgram::compile_expr(deg9))

  let mut inst5 = vm_play("bd")
  for _ in 0..<5 {
    inst5 = PatternExpr(Instruments(inst5, Leaf(vm_test_sound("cp"))))
  }
  ignore(ScoreProgram::compile_expr(inst5))

  let mut mod9 = vm_play("bd")
  let pair : PatternTree[ControlInput] = Combine(
    Sequence(ReadOnlyArray::from_array([Leaf(Value(0.9)), Leaf(Value(0.8))])),
  )
  for _ in 0..<9 {
    mod9 = PatternExpr(Control(mod9, Common(Gain), pair))
  }
  ignore(ScoreProgram::compile_expr(mod9))

  let sc4 = PatternExpr(
    Combine(
      Scramble(
        vm_play("bd"),
        @pattern.Scramble(4, probability=@pattern.Probability(0.5), seed=1),
      ),
    ),
  )
  assert_eq(ScoreProgram::compile_expr(sc4).static_cost_per_cycle, 4)

  let song_rate4 = ScoreProgram::compile_song(
    [
      SongSection::from_expr(
        start=@time.Rational::zero(),
        end=@time.Rational::from_int(1),
        rate=vm_ts(4L, 1L),
        root=vm_seq([vm_play("bd"), vm_play("sd"), vm_play("hh"), vm_play("cp")]),
      ),
    ],
    duration=@time.Rational::from_int(1),
  )
  assert_eq(song_rate4.static_cost_per_cycle, 16)
}

///|
/// The frames `expr` is refused for.
fn vm_refused_frames(expr : PatternExpr) -> Int32 {
  try ScoreProgram::compile_expr(expr) catch {
    StackDepthExceeded(frames) => frames
    _ => -1
  } noraise {
    _ => 0
  }
}

///|
test "ScoreVM: a stack and a sequence count the frames of their parts" {
  let notes = n => {
    ReadOnlyArray::makei(n, i => vm_play("bd", pitch=i.to_double()))
  }
  // Under a part of a stack wait its later siblings.
  inspect(
    vm_refused_frames(PatternExpr(Combine(Stack(notes(MAX_VM_FRAMES))))),
    content="0",
  )
  inspect(
    vm_refused_frames(PatternExpr(Combine(Stack(notes(MAX_VM_FRAMES + 1))))),
    content="2049",
  )
  // A sequence keeps one frame more, to go on over more than one cycle.
  inspect(
    vm_refused_frames(PatternExpr(Combine(Sequence(notes(MAX_VM_FRAMES - 1))))),
    content="0",
  )
  inspect(
    vm_refused_frames(PatternExpr(Combine(Sequence(notes(MAX_VM_FRAMES))))),
    content="2049",
  )
}

///|
test "ScoreVM: a choice between two patterns adds one frame to the deeper" {
  let note = vm_play("bd")
  let wide = frames => {
    PatternExpr(
      Combine(
        Stack(
          ReadOnlyArray::makei(frames, i => vm_play("bd", pitch=i.to_double())),
        ),
      ),
    )
  }
  let every = (base, alternate) => {
    vm_refused_frames(
      PatternExpr(Combine(Every(base, alternate, @time.CycleCount(2)))),
    )
  }
  inspect(every(note, wide(MAX_VM_FRAMES - 1)), content="0")
  inspect(every(note, wide(MAX_VM_FRAMES)), content="2049")
  inspect(every(wide(MAX_VM_FRAMES - 1), note), content="0")
  inspect(every(wide(MAX_VM_FRAMES), note), content="2049")
}

///|
test "ScoreVM: the longest way to a clock fits for as many notes as can match" {
  let mirrored = (expr : PatternExpr, times : Int32) => {
    for _ in 0..<times; expr = expr {
      continue PatternExpr(Combine(Reverse(expr)))
    } nobreak {
      expr
    }
  }
  let steps = PatternTree::Combine(
    Sequence([Leaf(Value(0.5)), Leaf(Value(0.8))]),
  )
  let gated = notes => {
    let note = PatternExpr(Control(vm_play("bd"), Common(Gain), steps))
    let chord = vm_stack(Array::make(notes, note))
    PatternExpr(Retrigger(chord, Struct(Leaf(()))))
  }
  // The steps of the control are the last change of the clock.
  let longest = MAX_VM_CLOCK_DEPTH - 1
  let program = ScoreProgram::compile_expr(
    mirrored(gated(MAX_VM_POINT_MATCHES), longest),
  )
  let events = ScoreVM().events(program, during=span_cycles(0, 1))
  assert_eq(events.length(), MAX_VM_POINT_MATCHES)
  let problem = Ok(ScoreProgram::compile_expr(mirrored(gated(1), longest + 1))) catch {
    problem => Err(problem)
  }
  assert_true(problem is Err(ClockDepthExceeded(129)))
}

///|
test "the clocks of an instrument do not add to those around the notes" {
  let depth = MAX_VM_CLOCK_DEPTH
  let mut voices = PatternTree::Leaf(vm_test_sound("cp"))
  for _ in 0..<depth {
    voices = Combine(Reverse(voices))
  }
  let mut expr = PatternExpr(Instruments(vm_play("bd"), voices))
  for _ in 0..<depth {
    expr = PatternExpr(Combine(Reverse(expr)))
  }
  let program = ScoreProgram::compile_expr(expr)
  let events = ScoreVM().events(program, during=span_cycles(0, 1))
  assert_eq(events.length(), 1)
}

///|
/// The notes of `note("notation")` over `cycles`, as "from-to pitch".
fn turns_heard(notation : String, cycles : Int32) -> Array[String] raise {
  let program = compiled_repeat_program("note(\"\{notation}\")")
  let during = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(cycles),
  )
  @score.ScoreVM()
  .events(program, during~)
  .map(event => {
    let { start, end, } = event.whole
    "\{start.to_double()}-\{end.to_double()} \{pitch_of(event.value)}"
  })
}

///|
test "a group in <> plays one step per cycle, and what is inside counts its own turns" {
  assert_eq(turns_heard("<60 61 62>", 4), [
    "0-1 60", "1-2 61", "2-3 62", "3-4 60",
  ])
  assert_eq(turns_heard("<60 <61 62>>", 4), [
    "0-1 60", "1-2 61", "2-3 60", "3-4 62",
  ])
  assert_eq(turns_heard("<60@3 61>", 5), ["0-3 60", "3-4 61", "4-7 60"])
  assert_eq(turns_heard("<60>", 2), ["0-1 60", "1-2 60"])
  assert_eq(turns_heard("<60@2>", 3), ["0-2 60", "2-4 60"])
  assert_eq(turns_heard("60 <61 62>", 2), [
    "0-0.5 60", "0.5-1 61", "1-1.5 60", "1.5-2 62",
  ])
  // Two turns of the group in one cycle.
  assert_eq(turns_heard("<60 61 62>*2", 1), ["0-0.5 60", "0.5-1 61"])
}

///|
test "each layer in <> has a length of its own" {
  let layers = turns_heard("<60 61, 70 71 72>", 6)
  let of = (tens : String) => layers.filter(note => note.contains(" \{tens}"))
  assert_eq(of("6"), [
    "0-1 60", "1-2 61", "2-3 60", "3-4 61", "4-5 60", "5-6 61",
  ])
  assert_eq(of("7"), [
    "0-1 70", "1-2 71", "2-3 72", "3-4 70", "4-5 71", "5-6 72",
  ])
}

///|
test "<> sounds as the same steps in [] slowed by their number, wherever notation is read" {
  for
    pair in [
      ("s(\"<bd sd hh>\")", "s(\"[bd sd hh]/3\")"),
      ("s(\"bd <sd hh>?\")", "s(\"bd [sd hh]/2?\")"),
      ("s(\"<bd sd>(3,8) hh\")", "s(\"[bd sd]/2(3,8) hh\")"),
      ("note(\"60*4\").s(\"<bass pad>\")", "note(\"60*4\").s(\"[bass pad]/2\")"),
      (
        "s(\"bd*4\").gain(\"<0.2 0.4@2 [0.6 0.8]>\")", "s(\"bd*4\").gain(\"[0.2 0.4@2 [0.6 0.8]]/4\")",
      ),
      (
        "s(\"ping\").slice(8, \"<0 3> 5\")", "s(\"ping\").slice(8, \"[0 3]/2 5\")",
      ),
      (
        "chord(\"<C G7 Am F>\").range(\"C3 C5\").voiceLead()", "chord(\"[C G7 Am F]/4\").range(\"C3 C5\").voiceLead()",
      ),
      ("note(\"<60 61 62>\").rev()", "note(\"[60 61 62]/3\").rev()"),
      ("note(\"<60 61 62>\").fast(3)", "note(\"[60 61 62]/3\").fast(3)"),
      ("note(\"<60 61> 62\").iter(4)", "note(\"[60 61]/2 62\").iter(4)"),
      (
        "note(\"<60 61 62>\").every(2, fast(2))", "note(\"[60 61 62]/3\").every(2, fast(2))",
      ),
    ] {
    let (turns, slowed) = pair
    let turns_program = compiled_repeat_program(turns)
    let slowed_program = compiled_repeat_program(slowed)
    for cycle in 0L..<8L {
      let heard = heard_in(turns_program, cycle)
      assert_true(!heard.is_empty(), msg=turns)
      assert_eq(heard, heard_in(slowed_program, cycle), msg=turns)
    }
  }
}

///|
test "a wrong bracket is named, and shown where it can be mended" {
  let refused = (notation : String) => {
    try @mini.project_notation("note", notation) catch {
      problem => problem.to_string()
    } noraise {
      _ => "read"
    }
  }
  inspect(
    refused("60 <61 62"),
    content=(
      #|position 3: This '<' starts a group. Add '>' after its last step.
    ),
  )
  inspect(
    refused("60 61> 62"),
    content=(
      #|position 5: This '>' closes no group. Add '<' before the first step of the group, or remove the '>'.
    ),
  )
  inspect(
    refused("60 61] 62"),
    content=(
      #|position 5: This ']' closes no group. Add '[' before the first step of the group, or remove the ']'.
    ),
  )
  inspect(
    refused("[60 61>"),
    content=(
      #|position 6: The group here starts with '[', so '>' cannot close it. Write ']' after its last step, or start the group with '<'.
    ),
  )
  inspect(
    refused("<60 61]"),
    content=(
      #|position 6: The group here starts with '<', so ']' cannot close it. Write '>' after its last step, or start the group with '['.
    ),
  )
  inspect(
    refused("[60 <61 62] 63"),
    content=(
      #|position 10: The group here starts with '<', so ']' cannot close it. Write '>' after its last step, or start the group with '['.
    ),
  )
  inspect(
    refused("60 <>"),
    content=(
      #|position 3: This '<' starts a group with no steps. Add a step before '>'; '~' is a rest.
    ),
  )
  inspect(
    refused("60 []"),
    content=(
      #|position 3: This '[' starts a group with no steps. Add a step before ']'; '~' is a rest.
    ),
  )
  inspect(
    refused("60 <"),
    content=(
      #|position 3: This '<' starts a group. Add a step and close the group with '>'.
    ),
  )
  inspect(
    refused("60<61 62>"),
    content=(
      #|position 2: expected separator between elements
    ),
  )
}

///|
test "voicing constraints name the bracket whose layers they refuse" {
  let refused = (score : String) => {
    try @mini.parse(score) catch {
      problem => problem.to_string()
    } noraise {
      _ => "read"
    }
  }
  inspect(
    refused("chord(\"<C, G>\").voiceLead()"),
    content=(
      #|position 7: parallel layers inside <...> are not supported with chord voicing constraints
    ),
  )
  inspect(
    refused("chord(\"[C, G]\").voiceLead()"),
    content=(
      #|position 7: parallel layers inside [...] are not supported with chord voicing constraints
    ),
  )
}

///|
test "the projection says how long each slot lasts and how many a step takes" {
  let steps = (notation : String) => {
    guard @mini.project_notation("note", notation) is Object(fields) &&
      fields.get("nodes") is Some(Array(nodes)) else {
      fail("no nodes: \{notation}")
    }
    nodes.map(node => {
      guard node
        is {
          "kind": String(kind),
          "from": Number(from, ..),
          "end": Number(end, ..),
          "slot": slot,
          "weight": Number(weight, ..),
          ..
        } else {
        fail("not a node: \{node.stringify()}")
      }
      let text = notation[from.to_int():end.to_int()].to_owned()
      match slot {
        String(slot) => "\{kind} \{text}: slots of a \{slot}"
        _ => "\{kind} \{text}: \{weight}"
      }
    })
  }
  @debug.debug_inspect(
    steps("60 <61@3 [62 63]>@2"),
    content=(
      #|[
      #|  "atom 60: 1",
      #|  "atom 61@3: 3",
      #|  "atom 62: 1",
      #|  "atom 63: 1",
      #|  "sequence 62 63: slots of a share",
      #|  "group [62 63]: 1",
      #|  "sequence 61@3 [62 63]: slots of a cycle",
      #|  "group <61@3 [62 63]>@2: 2",
      #|  "sequence 60 <61@3 [62 63]>@2: slots of a share",
      #|]
    ),
  )
  // A step alone still counts cycles, and so has a sequence around it.
  @debug.debug_inspect(
    steps("<60>"),
    content=(
      #|["atom 60: 1", "sequence 60: slots of a cycle", "group <60>: 1"]
    ),
  )
  @debug.debug_inspect(
    steps("<60 61, 62>"),
    content=(
      #|[
      #|  "atom 60: 1",
      #|  "atom 61: 1",
      #|  "sequence 60 61: slots of a cycle",
      #|  "atom 62: 1",
      #|  "sequence 62: slots of a cycle",
      #|  "parallel 60 61, 62: 1",
      #|  "group <60 61, 62>: 1",
      #|]
    ),
  )
}

///|
test "the visual editor says how long a pattern it can show" {
  let long = Array::makei(17, i => "\{60 + i}").join(" ")
  try @mini.project_notation("note", "<\{long}>") catch {
    problem =>
      inspect(
        problem.to_string(),
        content=(
          #|position 0: The visual editor shows patterns of up to 16 cycles; this one repeats after 17. Edit it as text.
        ),
      )
  } noraise {
    _ => fail("17 cycles were shown")
  }
  let sixteen = Array::makei(16, i => "\{60 + i}").join(" ")
  guard @mini.project_notation("note", "<\{sixteen}>") is Object(fields) else {
    fail("16 cycles were refused")
  }
  assert_eq(fields.get("span"), Some(Json::number(16.0)))
}

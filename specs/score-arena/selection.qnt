module selection {
  // Settings carry their source slot as a tag. Zero means no selection.
  type Selection = { image: int, settings: int }
  pure def fromSlot(i: int): Selection = { image: i, settings: i }
  type Decision = Replace | Restart | Reject | Expire
  type Phase = Idle | Published(int) | Checked({ slot: int, decision: Decision })
  // The reference tracks abstract identities independently of the mutable row.
  type Reference = { base: int, held: int }
  type State = { phase: Phase, selected: Selection, reader: int, expected: Reference }
  var s: State
  action init = s' = { phase: Idle, selected: fromSlot(0), reader: 0,
                       expected: { base: 0, held: 0 } }

  action transition(fault: str): bool = match s.phase {
    | Idle => any {
        // A follower may retain the selected image across multiple updates.
        s' = { ...s, reader: s.selected.image, expected: { ...s.expected, held: s.expected.base } },
        {
          nondet i = 1.to(3).exclude(Set(s.selected.image, s.reader)).oneOf()
          s' = { ...s, phase: Published(i) }
        }
      }
    | Published(i) => {
        nondet d = Set(Replace, Restart, Reject, Expire).oneOf()
        s' = { ...s, phase: Checked({ slot: i, decision: d }),
               selected: if (fault == "early") fromSlot(i) else s.selected }
      }
    | Checked(c) => {
        val expected = match c.decision {
          | Replace => { ...s.expected, base: c.slot }
          | Restart => { base: c.slot, held: 0 }
          | Reject => s.expected
          | Expire => s.expected
        }
        val accept = Set(Replace, Restart).contains(c.decision)
        val selected = if (not(accept)) s.selected
                       else if (fault == "partial") { ...s.selected, image: c.slot }
                       else fromSlot(c.slot)
        val reader = if (c.decision == Restart) 0
                     else if (fault == "aliasing" and s.reader != 0) selected.image
                     else s.reader
        s' = { phase: Idle, selected: selected, reader: reader, expected: expected }
      }
  }
  action step = transition("normal")
  action early = transition("early")
  action partial = transition("partial")
  action aliasing = transition("aliasing")
  val safe = s.selected == fromSlot(s.expected.base) and s.reader == s.expected.held
  val noRetainedReader = s.reader == 0 or s.reader == s.selected.image
}

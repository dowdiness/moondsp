///|
/// An address stops at a named reference. Its musical content, in contrast,
/// follows the definition. Neither contains the draft's source identities.
priv enum Address {
  Atom(String)
  Branch(String, Array[WrittenNode])
}

///|
/// Length-prefixed preorder. Every/jux reuse their receiver: encode a second
/// visit by its first-visit number, never an instruction offset or a hash.
fn ScoreWriter::write_address(
  self : ScoreWriter,
  root : WrittenNode,
  at : Int32,
) -> @layout.Address raise SongProblem {
  let words = []
  let pending = [root]
  let seen : Map[@layout.Node, Int32] = Map([])
  while pending.pop() is Some(node) {
    if seen.get(node.node) is Some(index) {
      words.push(-1 - index)
      continue
    }
    seen[node.node] = seen.length()
    match node.address {
      Atom(name) => {
        words.push(0)
        words.append(@layout.name_words(name))
      }
      Branch(label, children) => {
        words.push(children.length())
        words.append(@layout.name_words(label))
        for i = children.length() - 1; i >= 0; i = i - 1 {
          pending.push(children[i])
        }
      }
    }
  }
  Address(self.append(@layout.address_words(words), at))
}

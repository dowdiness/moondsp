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
) -> Int32 raise SourceProblem {
  let start = self.reserve(1, at)
  let pending = [root]
  let seen : Map[Int32, Int32] = Map([])
  while pending.pop() is Some(node) {
    let arity = self.reserve(1, at)
    if seen.get(node.offset) is Some(index) {
      self.words[arity] = -1 - index
      continue
    }
    seen[node.offset] = seen.length()
    match node.address {
      Atom(name) => {
        self.words[arity] = 0
        ignore(self.identity(name, at))
      }
      Branch(label, children) => {
        self.words[arity] = children.length()
        ignore(self.identity(label, at))
        for i = children.length() - 1; i >= 0; i = i - 1 {
          pending.push(children[i])
        }
      }
    }
  }
  self.words[start] = self.used - start - 1
  start
}

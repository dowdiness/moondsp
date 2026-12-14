///|
fn repeated_chords(count : Int32) -> String {
  let cycle = ["Cm9", "Bmaj9", "Bbmaj9", "Abmaj7#11"]
  let tokens : Array[String] = Array(capacity=count)
  for i in 0..<count {
    tokens.push(cycle[i % cycle.length()])
  }
  tokens.join(" ")
}

///|
test "bench/voicing/plan" (b : @bench.T) {
  let s4 = "chord(\"\{repeated_chords(4)}\").range(\"C3 D5\").voiceLead()"
  let s32 = "chord(\"\{repeated_chords(32)}\").range(\"C3 D5\").voiceLead()"
  let s128 = "chord(\"\{repeated_chords(128)}\").range(\"C3 D5\").voiceLead()"
  let s_ab =
    #|let prog = chord("Cm9 Bmaj9 Bbmaj9 Abmaj7#11");
    #|$: prog.range("C3 D5").voiceLead()
    #|$: prog.range("C3 D5").voiceLead("common")
    #|$: prog.range("C2 C5").spacing("drop2").voiceLead()
    #|$: prog.range("C2 D5").bass("root").voiceLead()
  let let_lines : Array[String] = [
    "let base = chord(\"\{repeated_chords(16)}\").range(\"C3 D5\").voiceLead();",
  ]
  for i in 0..<16 {
    let_lines.push("$: base.gain(0.05) // layer \{i}")
  }
  let s_many_lets = let_lines.join("\n")

  b.bench(name="4_chords", fn() { b.keep(try! parse_doc(s4)) })
  b.bench(name="32_chords", fn() { b.keep(try! parse_doc(s32)) })
  b.bench(name="128_chords", fn() { b.keep(try! parse_doc(s128)) })
  b.bench(name="ab_4_variants", fn() { b.keep(try! parse_doc(s_ab)) })
  b.bench(name="many_lets_16", fn() { b.keep(try! parse_doc(s_many_lets)) })
}

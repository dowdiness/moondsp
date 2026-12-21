///|
/// Parse Mini into a playable pattern. Use `events()` for the first cycle.
///
/// Supported forms:
/// - `let name = expr;` — immutable definitions before the final expression or `$:` lines
/// - A defined name is a primary expression; groups use `stack(name, ...)`
/// - `s("bd sd hh sd")` — drum sounds (space = sequence, comma = stack, brackets = sub-group)
/// - `note("60 64 67")` / `note("C4 E4 G4")` — MIDI note numbers or note names
/// - `chord("C Dm G7")` — chord names, each lowered to stacked note events
/// - Euclidean rhythms: `s("bd(3,8)")` distributes 3 pulses across 8 steps;
///   `s("bd(3,8,2)")` adds left-rotation; works on groups too: `s("[bd sd](5,8)")`
/// - Step operators (postfix on atoms or groups):
///   `bd*4` — replicate within slot (4 events in one slot);
///   `bd/2` — stretch within slot (`pat.slow(n)`);
///   `bd?` — degrade-by-50% (deterministic per-event drop);
///   stacks with euclid in left-to-right order: `bd*2(3,8)?` is legal
/// - Top-level stack lines: newline-separated lines (with optional `$:` prefix) stack top-level layers
/// - Method chains:
///   `.fast(n)`, `.slow(n)`, `.rev()`, `.iter(n)`, `.ply(n)`,
///   `.degradeBy(p)` (drop with probability p),
///   `.lpf(hz, resonance?)`, `.hpf(hz, resonance?)`, `.gain(g)`, `.pan(p)`,
///   `.room(send)`, `.delay(send)` (merge per-event controls),
///   `.every(n, fast(k)|slow(k)|rev)` (apply f every n cycles),
///   `.jux(fast(k)|slow(k)|rev)` — split stereo, apply f to right channel
pub fn parse(
  input : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
) -> @score.Pattern raise SourceProblem {
  guard !input.is_empty() else { raise Mistake(0, "empty input") }
  let p = Parser(input, catalog~)
  p.parse_bindings()
  let root = p.resolve_layers()
  let live = reachable_expressions(p.expressions, Pattern(root))
  let builder = MiniDocBuilder()
  builder.build_expressions(p.expressions, live)
  let doc = builder.expression_docs[root.0]
  check_doc_lowerable(doc, builder.layers)
  p.construction.require_lowerable()
  let snapshot = doc.lower() catch { error => raise lowering(error) }
  let nodes = lower_expr_graph_to_compiled(p.expressions, live)
  let layers = ScoreLayers([], p.expressions, Pattern(root), [])
  @score.Pattern::from_compiled(
    nodes[root.0],
    snapshot,
    samples=layers.samples(All),
  )
}

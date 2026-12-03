# Graph facade/internal model parity

`graph/internal/model` is the canonical owner of raw graph-node storage and
node-kind semantics. The public `graph/` package intentionally does **not**
re-export that raw model surface directly. It keeps graph-owned wrappers so the
supported downstream import path and generated interface stay anchored at
`dowdiness/moondsp/graph`.

## Compatibility policy

| Duplicated concept | Policy | Rationale |
| --- | --- | --- |
| `DspNode` | Keep wrapped by the public facade. | `GraphDocument`, built from named `(String, DspNode)` entries, is the authoring exchange type; facade `DspNode` inputs are node names. The facade owns the supported origin path while raw storage, which addresses inputs by position, remains internal. |
| `DspNodeKind` | Keep a facade enum mirrored from the model enum. | Public compile/control/topology errors mention node kinds; those signatures should stay graph-owned. Exhaustive conversion catches new model variants. |
| `GraphParam` | Keep a facade enum mirrored from the model enum. | Params appear in public controls, bindings, and errors. The facade maps params to the model at package boundaries. |
| `GraphControl` | Keep wrapped by the public facade. | Runtime control messages cross into model/runtime internals, but callers should construct and inspect them through `graph/`. |
| `GraphControlKind` | Keep a facade enum mirrored from the model enum. | The public facade exposes stable read-only control classification without exposing internal control storage. |
| `NodeSpanning`, `NodeFoldable`, `NodeStateful`, `NodeEditable` | Keep facade traits mirrored from model traits. | Public capability traits remain graph-owned and delegate to model semantics for `DspNode`. |
| Internal model helpers (`map_node_inputs`, `clone_node`, `node_param`, validation helpers) | Do not re-export unless a concrete public use case appears. | They are implementation hooks for template/runtime/staging internals, not downstream authoring API. |

This is a deliberate wrapper policy, not accidental duplication. If a future
change re-exports any of these model types, review `graph/pkg.generated.mbti`
for origin-path drift and update this document together with ADR-0015 if the
public compatibility policy changes.

## Conversion inventory

| Conversion/wrapper | Direction | Expected status |
| --- | --- | --- |
| `DspNode::named` / `DspNode::resolve` | model ↔ facade | Private bridge that names a raw node's input positions from the document's node names, or resolves input names back to positions; `GraphDocument::of` reports an unknown input name as `MissingNodeId`. |
| `GraphControl::from_model` / `GraphControl::raw` | model ↔ facade | Private bridge for control binding, identity, runtime, and staging code. |
| `dsp_node_kind_from_model` | model → facade | Exhaustive mapping for public errors, accessors, and tests. |
| `GraphParam::to_model` | facade → model | Exhaustive mapping for controls, bindings, and identity helpers. |
| `graph_param_from_model` | model → facade | Exhaustive mapping for public controls, bindings, and errors. |
| `graph_control_kind_from_model` | model → facade | Exhaustive mapping for public `GraphControl::kind`. |
| `node_accepts_param` facade function | facade → model | Public forwarding function; parity is checked against model behavior. |
| Node trait impls for facade `DspNode` | facade → model | Public trait surface delegates to model `node_*` semantics. |

## Guardrails

- `graph/graph_model_facade_parity_wbtest.mbt` checks constructor forwarding,
  enum conversion, control conversion, param acceptance, and trait behavior
  against `graph/internal/model`.
- `scripts/check-graph-model-facade-parity.sh` parses generated `.mbti` files
  and fails when mirrored variants, public `DspNode`/`GraphControl` methods,
  `node_accepts_param`, or Node trait shapes drift.
- `scripts/check-architecture-boundaries.sh` runs the parity script so regular
  boundary validation catches facade/model drift.

When adding a graph node kind, param, control variant, or public model method,
update the internal model, public facade conversion/wrapper, parity tests, and
then run:

```bash
moon check
moon test
moon info
scripts/check-public-boundary.sh
scripts/check-architecture-boundaries.sh
```

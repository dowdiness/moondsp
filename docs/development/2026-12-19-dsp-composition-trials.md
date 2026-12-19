# Composing the same four signal paths three ways

The [#395](https://github.com/dowdiness/moondsp/issues/395) trials keep
[construction and state ownership](https://github.com/dowdiness/moondsp/issues/393)
explicit. Call a constructor again for fresh state. Each connection
receives an already initialized child. A reference to that child can
still be used to push it or change a parameter. Reading a saved sample
has no effect. Calling the child again advances it.

## What the author writes

In the [stages](../../dsp/candidate_stages_test.mbt), direct structs
name the children and spell out each tick. A private Float-to-Float
trait lets the test driver take any complete stage. Only `Chain[A,B]`
uses the child types to compose two stages. `Callbacks` captures the
children at construction and composes ordinary functions. It must carry
a second function for reset. The three PM voices use the same oscillator
and gain primitives. None calls another implementation of the voice.

```moonbit
let m = PhaseRead(Sine, 660.0)
let i = Level(0.1875)
let c = PhaseRead(Sine, 220.0)
// Pick one line per construction. Reusing m or c would share its phase.
let direct = DirectPM::{ modulator: m, index: i, carrier: c }
let typed = Chain(Chain(m, i), c)
let functions = Callbacks(m).then(Callbacks(i)).then(Callbacks(c))
let wrapped = Callbacks(Chain(Chain(m, i), c))
// Inside a driver with T : TrialStage
let y = voice.tick(x)
voice.reset()
```

The fourth line is a follow-up control. It puts one pair of callbacks
around a complete typed path. It lets us isolate the cost of dispatch
between children. The four kernels, branches and clock exercise it.
The Double plate comparison uses the original three forms.
With a concrete `Chain` outside the bounded driver, write
`TrialStage::tick(typed, x)` and `TrialStage::reset(typed)`. A bare
`typed.tick(x)` requires promoting that trait method with `extend`.

A few limits of moonc `ca74ebe6d` shaped the experiment.

* `#valtype struct V { mut n : Int32 }` fails at construction of the type
  (4173) on all three targets. There is no executable nested mutable value
  to test for lost writes. Use immutable values for parameters and
  references for advancing children. Copying the handle aliases the state.
  The same diagnostic rejects a `#valtype` pair with fields of type A
  and B in a generic struct, even with both fields immutable.
* A concrete immutable `#valtype` counter worked on all three targets.
  Discarding the returned counter left its owner's count at zero.
  Assigning it back advanced the owner to one and a second write through
  another handle advanced it to two. The snapshot still read zero.
* `trait Stage[A,B] { ... }` fails to parse (3002). Put parameters on
  the struct. Specialize the trait signature for each signal family.
* Two closures over one `let mut n = 0` shared updates and reset on all
  targets. A second call to the factory stayed independent. A bare tick
  closure offers no way to select or reset its captured children.

### [One clock and a tape](../../dsp/candidate_clock_test.mbt)

```moonbit
let clock = CellClock()
let tape = Tape(frames)
// Choose one
let direct = DirectClock::{ clock, tape }
let typed = Chain(clock, tape)
let functions = Callbacks(clock).then(Callbacks(tape))
// In the selected voice's driver
clock.apply(Push)
let dry = voice.tick(8.0)
voice.reset()
```

The score holds the original handle. Push changes the next phase advance,
so the first changed sound is at 290994 or 290995 for pushes at 290993
or 290994. The tape records the same dry value and keeps its absolute
position across a voice reset. A second construction plays uninterrupted
when only the first voice resets at 47. Unplugging the tape leaves
[the one-clock reference](2026-12-18-dsp-clock-replay.md).

### [Six strikes](../../dsp/candidate_plate_test.mbt)

```moonbit
let p = state.voices[i]
let port = HitPort(state.a[i], t.a)
// Choose one
let direct = DirectPlate::{ plate: p, port }
let typed = Chain(p, port)
let functions = PlateCall::{ run: (x, n) => port.record(p.tick(x), n) }
// In the driver, with zeroed contact counts at n
sum += independent[i].send(x, n)   // A returns the displacement used by C
t.shared[n] = shared.send(input, n) // B after summing inputs
t.summed[n] = after_sum.record(sum, n) // C after summing displacements
state.reset()
```

`HitPort` holds a threshold of 0.20 with an independent previous value
per detector. Its trace can accumulate simultaneous contacts. The bank
owns all plates and detector histories, so reset can reuse the wiring.
Double and frame index require a second signature (`PlatePath`) for
typed composition. A local closure can bind the same threshold without
a new generic operation. The surrounding sample loop still owns ordering,
simultaneous strikes and the distinction between A, B and C.

## Checks before measurement

| Workload | Independent comparison | Result on Native, JS and Wasm-GC |
|---|---|---|
| [Two branches](../../dsp/candidate_replay_test.mbt) | #675 scalar history, two input streams, five scores, three schedules, either order, with and without recording | 3,840 replays per form matched. Aliasing gives 0 then 1, next read 1.5 |
| Echo and filter | Indexed one-cell echo with feedback 0.5 then gain 0.75. Gain 0.75 then one pole with g = Float(exp(−1/240)) | All Float bits matched |
| Phasor and PM | Compute Q0.32 phase from age. Saw at 220 Hz with x/8 read offset. Sine at 660 Hz with offset x drives a 220 Hz sine at 0.1875 turns per unit | All Float bits matched, including wraps |
| #672 clock | Absolute frame replay without the tape, three 768,000-frame scores, five partitions and shorter ordered resets | Samples, tape, operation frames, hits and final state matched |
| [#673 plates](2026-12-18-dsp-plate-replay.md) | Double, decay ×4, six partitions, 120,000 frames | A/B/C counts 0/8/8. B and C at 22696, 27972, 28448, 28998, 30043, 30621, 31653, 34301. Both dry traces and final state matched their references |

The four kernels use `x[n] = ((73n mod 257) − 128) / 512`, 4,099
frames with reset before 317, sizes 1, 64, 128, 256 and two uneven
schedules including empty blocks. Compare finite bits within each target
with unchanged arithmetic. The oracle shares scalar sine evaluation, the
clock and plate leaves. It independently computes phase indices, event
positions and wiring. The [earlier laws](2026-12-18-dsp-composition-laws.md)
bound what can be rearranged.

Isolated faults on all three targets exposed a second recording tick
(frame 5, 0 became −0.5), shared lines (frame 0, 0 became 0.1), incomplete
closure reset (pole at 317), accumulated offset (phasor at 1), a second
clock or plate tick (frame 0) and C listening to B (23, expected 0/1,
observed 0/0 after resetting B alone). All were reverted.
Reversing the typed children also caught a subtle numerical change.
Moving a gain of 0.75 through the linear echo changed the intermediate
Float rounding. The first mismatch was at frame 23 (0.00177617 vs
0.0017761737), with maximum absolute error 1.49 × 10⁻⁸. Even this
linear example needs a fixed operation order for exact replay.

Run `NEW_MOON_MOD=0 moon test dsp --target native --release`, then repeat for
`js` and `wasm-gc`. See the [host measurements](../performance/2026-12-19-dsp-composition.md)
for dispatch, allocation and code size.

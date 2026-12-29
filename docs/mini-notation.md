# Mini notation

`mini/` parses compact text patterns into `Pat[ControlMap]` for the
scheduler and browser live-coding surface. Mini owns event timing and numeric
controls, not DSP graph topology; see
[`mini-graph-authoring-boundary.md`](mini-graph-authoring-boundary.md) for the
contract that bridges Mini events into graph templates. Production parsing is
still the hand-written MoonBit parser; the loom CST work remains an evaluation
path under `specs/loom-mini-cst/`.

Sounds of your own go above the score, in the
[sound notation](sound-notation.md).

## Browser live examples

In the live app, open **Help** and select an example; it plays at once:

- [Rotating ratchets](../examples/iter-and-ply.mini) pairs `.iter(4)` cyclic
  rotation on the pluck with `.every(4, ply(2))` percussion ratchets, `@n`
  duration weights, and voiced extended chords.
- [Sliced mbira](../examples/sliced-mbira.mini) combines `.loopAt(2)` and
  `.slice()` on factory samples with `.iter(4)`, `.ply(2)`, and reversed
  kalimba.
- [Sidechain pulse](../examples/sidechain-pulse.mini) pairs kick-triggered
  `.duck(...)` on bass, pad, and pluck with top-level `master(0.35, 0.45);` bus
  saturation and glue.
- [Extended harmony](../examples/extended-harmony-study.mini) showcases extended
  chord symbols (`Cm9`, `Abmaj7#11`, `G7b13`), slash bass (`Fmaj7/C`), and
  explicit note-name (`{C3,Eb3,G3,Bb3,D4}`) vs. MIDI voicings.
- [Voice leading A/B](../examples/voice-leading-ab.mini) compares parallel
  triads with `.range()`, `.spacing("drop2")`, `.top()`, and deterministic
  `.voiceLead()` / `.voiceLead("common")`.
- [Overlay groove](../examples/overlay-groove.mini) layers drums, bass, and
  stereo melodies with `+`; a parenthesized `.slow(2)` affects both melodies.
- [Grouping A/B](../examples/overlay-grouping.mini) plays `kick + hats.fast(2)`
  followed by `(kick + hats).fast(2)`: hear only the hats speed up, then both
  layers. The two sections last 20 seconds in total at BPM 96.
- [Space in the groove](../examples/rests-and-gates.mini) combines `~` rests
  with two gate lengths so the pulse stays fixed while notes leave audible room.

## Syntax reference

This is the canonical syntax reference. The live app embeds the HTML block below
at build time; edit it here rather than maintaining a second copy in the app.
The HTML also renders directly in Markdown viewers without a Markdown parser
in the browser bundle. Keep each runnable example in a standalone
`<p><code>…</code></p>` on one source line. Use `<br>` for line breaks.
The documentation check parses these scores and the fenced Mini examples
below, skipping inline fragments in explanatory text.

<!-- LIVE_SYNTAX_REFERENCE_START -->
<h2 id="top-level-forms">Sounds</h2>
<dl>
  <dt>note("E4 G4")</dt><dd>note names or MIDI numbers</dd>
  <dt>chord("Am G")</dt><dd>chords</dd>
  <dt>s("bd hh sd hh")</dt><dd>sounds by name, each at its own pitch. Drums: bd kick, sd snare, hh closed hat, oh open hat, cp clap, boom long kick, tom, rim, cowbell, shaker, crash</dd>
  <dt>.s("bass pad")</dt><dd>what plays each note, per step: triangle (the default), bass, pad, pluck, sawtooth, epiano, organ, marimba, bell, glass, harp, strings, brass, flute, lead, sub, acid, or any other sound</dd>
  <dt>.transpose(n)</dt><dd>shift notes, finished chord voicings, and sounds played by name by n integer semitones (also inside <code>.every()</code> and <code>.jux()</code>)</dd>
</dl>
<p><code>let hook = note("B4 D5 A5@4 F#5 G5"); let harmony = chord("Gmaj7 Aadd9").range("F#3 B4").voiceLead().slow(2); hook.transpose(3).s("piano_c6") + harmony.transpose(3).s("pad")</code></p>
<p class="cheat-note">Each note takes the instrument at its onset and keeps it while it sounds. <code>s("bass")</code>, <code>s("sub")</code>, <code>s("acid")</code> and <code>s("boom")</code> play C2, <code>s("tom")</code> plays A2, a sample plays the pitch it was recorded at, and every other instrument plays C4. <code>.s("…")</code> after it keeps that pitch and replaces the sound. The built-in drums sound the same at any pitch, except <code>boom</code>, <code>tom</code> and <code>crash</code>.</p>
<p class="cheat-note">Notes: <code>C4</code> = MIDI 60 (<code>C-1</code> = 0 through <code>G9</code> = 127). Use <code>#</code> or <code>b</code> for accidentals; octave defaults to 4.</p>
<p class="cheat-note">Chords: <code>C</code> major, <code>Cm</code> minor; also <code>7</code>, <code>maj7</code>, <code>m7</code>, <code>dim</code>, <code>aug</code>, <code>sus2</code>, <code>sus4</code>, <code>6</code>, <code>m6</code>, <code>add9</code>, <code>9</code>, <code>maj9</code>, <code>m9</code>, <code>mMaj9</code>, <code>11</code>, <code>m11</code>, <code>13</code>, <code>maj13</code>, <code>m13</code>. Append compact modifiers (<code>b5</code>, <code>#5</code>, <code>b9</code>, <code>#9</code>, <code>#11</code>, <code>b13</code>, <code>add9</code>, <code>add11</code>, <code>add13</code>, <code>no3</code>, <code>no5</code>) and slash bass (<code>Fmaj7/C</code>, <code>Cm9/G/2</code>) without parentheses or colons. Write exact voicings as note names with octaves (<code>{C3,Eb3,G3,Bb3,D4}</code>) or MIDI integers (<code>{48,51,55,58,62}</code>), strictly ascending with no spaces, and mix all three freely in one pattern. In <code>chord("C+7")</code>, the quoted <code>+</code> is part of the chord name, not an overlay.</p>

<h2 id="chord-voicing">Chord voicing</h2>
<dl>
  <dt>.range("C3 D5")</dt><dd>constrain chord voicings to an inclusive pitch range (default <code>"C3 C5"</code> when another voicing option is set)</dd>
  <dt>.spacing("close")</dt><dd>choose voicing spacing: <code>"close"</code> (default) or <code>"drop2"</code></dd>
  <dt>.top("D4")</dt><dd>constrain the highest sounding tone to an exact pitch (<code>"D4"</code>) or pitch class (<code>"D"</code>)</dd>
  <dt>.bass("root")</dt><dd>constrain the lowest sounding tone to <code>"root"</code> or a pitch class (e.g. <code>"G"</code>)</dd>
  <dt>.voiceLead()</dt><dd>voice-lead consecutive chords deterministically: <code>"nearest"</code> (default, also with no argument) or <code>"common"</code> (common-tone first)</dd>
</dl>
<p><code>chord("Cm9 Bmaj9 Bbmaj9 Abmaj7#11").range("C3 D5").voiceLead().slow(4)</code></p>
<p class="cheat-note">Voicing methods must come right after <code>chord("…")</code>, a <code>let</code> binding of one, or another voicing method, and are resolved at compile time. Explicit <code>{…}</code> voicings are validated against <code>.range()</code>, <code>.top()</code>, and pitch-class <code>.bass()</code> without being revoiced.</p>

<h2 id="samples">Samples</h2>
<p class="cheat-note">Live and the CLI keep mono and stereo WAV or FLAC recordings in their original layout by default. Omitting <code>channels</code> means <code>"channels":"preserve"</code>. To average stereo channels, import a manifest such as <code>{"samples":[{"name":"forest","file":"forest.wav","root":"C4","channels":"mono"}]}</code>. Live keeps this choice when you reconnect or replace the file. Stereo <code>.pan(0)</code> keeps both channels at unity. Moving left or right fades only the opposite channel. Mono keeps equal-power pan.</p>
<p class="cheat-note">In Live, open Sounds → Local samples, choose a WAV or FLAC, enter <code>breath</code> and root <code>A4</code>, then Add. Prepared means you can preview it. Press Play to load it into the engine. Loaded confirms installation. A refused replacement keeps the previous sound. Try <code>s("bd breath hh breath")</code> or <code>note("A4 A5").s("breath") + s("piano_c4")</code>. Export the manifest separately from the score. After reloading, import the manifest and reconnect each local file. The command line reads the same JSON when it is named <code>samples.json</code> and lies beside the score.</p>
<dl>
  <dt>s("piano_c4")</dt><dd>a recorded sample at the pitch it was recorded at</dd>
  <dt>note("C4 E4").s("piano_c4")</dt><dd>a sample at each note's pitch, transposed by playing it faster or slower</dd>
  <dt>piano_c2 piano_c4 piano_c6</dt><dd>grand piano</dd>
  <dt>upright_a4</dt><dd>upright piano</dd>
  <dt>mbira_e3 mbira_b4 mbira_fs5</dt><dd>mbira</dd>
  <dt>kalimba_cs5 kalimba_g5</dt><dd>kalimba</dd>
  <dt>ping burst</dt><dd>a decaying sine ping (A4) and a short noise burst</dd>
</dl>
<p class="cheat-note">Each factory recording's name ends in its root note; <code>s</code> is a sharp, so <code>mbira_fs5</code> is F#5. A note far from that root sounds less like the instrument, so pick the sample nearest your notes. Built-in sounds are not equally loud: level them by ear with <code>.gain</code>. The factory recordings come from the Versilian Community Sample Library (CC0). A sample plays silence until it has loaded; the status line below the editor names samples still loading and any that failed.</p>
<dl>
  <dt>.begin(n)</dt><dd>lower boundary of the playback slice, as a fraction of the sample from 0 to 1 (default 0)</dd>
  <dt>.end(n)</dt><dd>upper boundary of the playback slice, as a fraction of the sample from 0 to 1 (default 1)</dd>
  <dt>.speed(n)</dt><dd>playback rate; 2 is twice as fast and an octave up, and a negative rate plays backwards (default 1)</dd>
</dl>
<p><code>s("piano_c4*4").begin("0 0.25 0.5 0.75").end(0.5)<br>s("kalimba_g5(3,8)").speed(-1).end(0.22)<br>note("C4").s("mbira_b4").speed(sine.range(0.5, 2))</code></p>
<p class="cheat-note">These three controls take a number, a pattern, or a signal. <code>begin</code> and <code>end</code> are fixed when a sample starts; <code>speed</code> follows its value while the sample sounds. When <code>begin</code> is not below <code>end</code>, the sample plays nothing. Forward playback starts at <code>begin</code>; backward playback starts at the <code>end</code> side of the slice. <code>speed</code> multiplies the note's transposition.</p>
<p class="cheat-note">A short reversed note can finish while it is still playing the quiet tail of the recording. Moving <code>.end()</code> earlier skips that tail. In the kalimba example, <code>.end(0.22)</code> keeps the first 22% of the recording. Choose the boundary for your sample and phrase, or leave <code>.end()</code> unset to reverse from the recording's end.</p>

<dl>
  <dt>.slice(n, "indices")</dt><dd>divide the recording into n equal parts numbered 0 through n−1</dd>
  <dt>.loopAt(n)</dt><dd>adjust the playback rate to fit the full recording into n cycles (n &gt; 0) and multiply the pattern’s duration by n</dd>
</dl>
<p><code>s("ping").slice(4, "0 ~ [1 2] 3")</code></p>
<p class="cheat-note">The index pattern sets the rhythm. Play the first quarter, rest for one beat, play slices 1 and 2 on the third beat, then play slice 3. Append <code>.rev()</code> to reverse the order of events in the cycle, or <code>.speed(-1)</code> to play each slice backwards.</p>
<p><code>s("ping").loopAt(2)</code></p>
<p class="cheat-note">At 120 BPM two cycles last four seconds. The ping plays more slowly and sounds lower. Adding <code>.speed(2)</code> doubles the fitted rate, so the recording ends after two seconds and the next trigger still comes at four seconds.</p>
<p><code>s("ping").slice(4, "0 1 2 3").loopAt(2)</code></p>
<p><code>s("ping").loopAt(2).slice(4, "0 1 2 3")</code></p>
<p class="cheat-note">Try these lines separately. In the first, <code>.loopAt(2)</code> stretches the four triggers across two cycles, one per second at 120 BPM. In the second, the final <code>.slice()</code> supplies four triggers per cycle, one every half second. Both use the same fitted playback rate.</p>

<h2 id="method-chains">Sound shape</h2>
<p class="cheat-note">Shape any sound—notes, chords, samples, and drums—with filters, and most of them with envelopes: LPF softens high frequencies, HPF clears low frequencies, and the optional second argument emphasizes the cutoff frequency.</p>
<dl>
  <dt>.pan(n)</dt><dd>left −1, center 0, right 1</dd>
  <dt>.room(n)</dt><dd>send 0–1 into the shared room reverb</dd>
  <dt>.delay(n)</dt><dd>send 0–1 into the shared tempo-synced stereo delay</dd>
  <dt>.duck(n)</dt><dd>sidechain ducking depth triggered by kick (<code>bd</code>) onsets, 0–1. An instrument or a sample of your own called <code>bd</code> triggers it too</dd>
  <dt>.attack(s)</dt><dd>fade in over s seconds</dd>
  <dt>.hold(s)</dt><dd>stay at peak volume for s seconds</dd>
  <dt>.decay(s)</dt><dd>fall over s seconds, after attack and hold, to the sustain</dd>
  <dt>.sustain(n)</dt><dd>level after the fall, 0–1</dd>
  <dt>.release(s)</dt><dd>fade out over s seconds</dd>
  <dt>.gate(n)</dt><dd>sound for n of each step, from 0 to 1</dd>
  <dt>.gain(n)</dt><dd>level of any sound; 0 is silent, 1 keeps the template level</dd>
  <dt>.lpf(hz, resonance?)</dt><dd>reduce frequencies above hz, which must be finite and above 0; resonance/Q must be from 0.0001 to 1000 (default 0.707)</dd>
  <dt>.hpf(hz, resonance?)</dt><dd>reduce frequencies below hz, which must be finite and above 0; resonance/Q must be from 0.0001 to 1000 (default 0.707)</dd>
  <dt>.param("name", value)</dt><dd>set a named control declared on a host-defined instrument (number, pattern, or signal), validated against its declared range at compile time. Sounds without the control stay as they are, but one written before it must have it. A sound does not count once a later <code>.s</code> always replaces it: <code>.s("loud")</code> and <code>.s("loud,~")</code> do, while <code>.s("loud ~")</code>, <code>.s("loud?")</code> and <code>.s("loud(3,8)")</code> leave room for it. Layers are judged one by one. A sound in a rhythm without hits, such as <code>bell(0,8)</code>, does not count either</dd>
</dl>
<p><code>s("bd hh*4").lpf(4000).slow(2) +<br>note("E4").slow(4).gain(0.6).lpf(1800, 2).hpf(80).room(0.35)</code></p>
<p class="cheat-note">Resonance is the filter Q: it defaults to <code>0.707</code> when omitted and must be from 0.0001 to 1000. Higher values create a stronger peak around the cutoff frequency.</p>
<p class="cheat-note"><code>.room(0)</code> is dry and is the default; <code>.room(1)</code> is the maximum send. Here the drums stay dry and the note sends at 0.35. Both keep their dry signal.</p>
<p class="cheat-note">Envelopes apply to samples and to bd, sd, cp, hh, oh, triangle, bass, pad, pluck, sawtooth, epiano, organ, strings, brass, flute, lead, sub and acid. The other instruments have a shape of their own and refuse them. Each time is in seconds, from 0 to 3600. A note keeps the envelope that it starts with, also when a pattern or a signal changes it while the note sounds.</p>
<p><code>note("E4")<br>&nbsp;&nbsp;.attack(0.01).hold(0.1)<br>&nbsp;&nbsp;.release(0.2)</code></p>
<p class="cheat-note">0.31 seconds total, independent of tempo. Omit hold to follow the pattern's note length. Omitted parts use the sound's defaults; release starts from the current level.</p>
<p><code>note("E4 G4 A4 B4").s("organ")<br>&nbsp;&nbsp;.decay("0.1 0.1 0.1 0.6")<br>&nbsp;&nbsp;.release(0.2)</code></p>
<p class="cheat-note"><code>.decay</code> falls to the <code>.sustain</code> of the score, or else to that of the sound, or else to 0. So <code>.decay(0.1)</code> makes a short, struck note of a held one. Write <code>.sustain(0)</code> too on bass, pad, triangle, sawtooth, brass, flute and lead, which stay at a level of their own. Give each note its own time with a pattern, as with <code>.gain("0.8 0.4")</code>.</p>
<p class="cheat-note"><code>.gate(0.4)</code> keeps every onset in place and scales each note's sounding duration to 40% of its step, leaving the rest silent. <code>.gate(0)</code> is silent; <code>.gate(1)</code> keeps the full step. The gate follows tempo and accepts any decimal from 0 to 1 without affecting exact-time precision. An explicit <code>.hold(s)</code> uses physical seconds instead and overrides the event-derived ending. On samples and most sounds, it also takes the place of the decay and the sustain. On epiano, organ, strings, brass, flute, lead, sub, acid and sounds of your own, the <code>.decay</code> follows it. With a decay, such a note lasts at least for its attack and hold, and longer if its gate is; without one, it ends after them, whatever its gate is.</p>
<p class="cheat-note">Room and delay are shared stereo effects for every part. Delay locks to the active BPM (default 0.75 beats left / 1.0 beat right, feedback 0.42, damping 0.35). Configure the shared delay bus at the top level with <code>delay(left_beats, right_beats?, feedback?, damping?);</code> before a pattern or song (omitting <code>right_beats</code> defaults to <code>left_beats</code>; feedback and damping range from 0 to 0.95). The shared delay buffer has a 2-second maximum length; longer beat values at low BPM are clamped to 2 seconds. Both tails continue across note endings, section changes, <code>silence()</code>, and live edits. Pause freezes playback and effect tails; Play resumes them. Restart clears the room and delay state.</p>
<p class="cheat-note"><code>.duck(0)</code> is off (default); <code>.duck(0.8)</code> ducks a voice by 80% on every <code>bd</code> kick onset and releases smoothly over 160 ms, leaving the kick itself full-scale even when applied to a <code>stack</code>. Shape the shared master bus at the top level with <code>master(drive, compression?);</code> (both 0–1; omitted <code>compression</code> defaults to 0; <code>master(0, 0)</code> is transparent bypass) for soft-knee saturation and bus glue without harsh clipping.</p>
<p class="cheat-note"><code>.gain(n)</code>, <code>.pan(n)</code>, <code>.room(n)</code>, <code>.delay(n)</code>, <code>.duck(n)</code>, <code>.lpf(hz, resonance?)</code>, and <code>.hpf(hz, resonance?)</code> apply to every sound, including drums (except that the <code>bd</code> kick trigger never self-ducks).</p>

<h2 id="changing-values">Values that change over time</h2>
<p class="cheat-note">Controls such as <code>.gain(n)</code> and <code>.pan(n)</code> take a number, a quoted pattern of numbers, or a signal. A sounding note follows these changes, including its release. Its envelope does not: <code>.attack</code>, <code>.hold</code>, <code>.decay</code>, <code>.sustain</code> and <code>.release</code> are chosen when a note starts.</p>
<dl>
  <dt>.gain("0.3 0.8")</dt><dd>step through values; quoted notation works as in <code>note("...")</code>, except <code>?</code></dd>
  <dt>sine cosine saw isaw tri square</dt><dd>continuous signals from 0 to 1, one period per cycle</dd>
  <dt>ramp</dt><dd>rise from 0 to 1 once over the first cycle, then hold 1</dd>
  <dt>.fadeIn(n)</dt><dd>fade up from silence over n cycles</dd>
  <dt>.fadeOut(n)</dt><dd>fade to silence over n cycles, then stay silent</dd>
  <dt>.range(from, to)</dt><dd>map signal 0 to <code>from</code> and 1 to <code>to</code>; <code>saw.range(1, 0)</code> falls from 1 to 0</dd>
  <dt>.slow(n) .fast(n)</dt><dd>stretch or speed up a signal</dd>
</dl>
<p><code>note("C2").slow(4)<br>&nbsp;&nbsp;.lpf(saw.range(200, 4000).slow(4))<br>&nbsp;&nbsp;.pan(sine)</code></p>
<p class="cheat-note">A note starts from the value at its onset, then follows once per audio block. Limits such as room and delay 0–1 apply to every value a pattern or signal can take.</p>
<p><code>note("C3").slow(4).release(2).fadeOut(4)<br>&nbsp;&nbsp;.lpf(ramp.range(200, 4000).slow(4))</code></p>
<p class="cheat-note">The other signals repeat every period. <code>ramp</code> runs once from the start of the section, or outside a song from where the pattern enters (playback, or the live edit that added or changed it), and then keeps its end value, through the release and the following cycles. Reversing a pattern changes event order, not the direction of a ramp. Changing a loop member restarts its ramp at the edit, without rewinding the pattern. A tempo change alone preserves its progress. <code>.fadeIn(n)</code> is <code>.gain(ramp.slow(n))</code> and <code>.fadeOut(n)</code> is <code>.gain(ramp.range(1, 0).slow(n))</code>; both multiply any other gain.</p>

<h2>Rhythm</h2>
<p class="cheat-note">One cycle is one bar of four beats. BPM counts beats: at the default 120 BPM, one cycle lasts two seconds, so <code>s("bd hh sd hh")</code> plays quarter notes.</p>
<dl>
  <dt>.fast(n)</dt><dd>n× faster</dd>
  <dt>.slow(n)</dt><dd>n× slower; explicit envelope seconds stay unchanged</dd>
  <dt>.late(offset)</dt><dd>delay by offset cycles (signed decimal or exact fraction, e.g. <code>0.125</code>, <code>1/8</code>, <code>-1/3</code>)</dd>
  <dt>.early(offset)</dt><dd>advance by offset cycles (signed decimal or exact fraction; equivalent to <code>.late(-offset)</code>)</dd>
  <dt>.rev()</dt><dd>reverse events within each cycle</dd>
  <dt>.iter(n)</dt><dd>rotate the cycle left by 1/n each cycle, returning after n cycles</dd>
  <dt>.loopCycle(start, cycles?)</dt><dd>loop one cycle, or several in a row, starting at cycle start (first cycle is 0; default 1 cycle)</dd>
  <dt>.scramble(n, p?, seed?)</dt><dd>replace each of n slots with a random one, with probability p (default 1) and deterministic seed (default 0)</dd>
  <dt>.ply(n)</dt><dd>repeat each event n times inside its original time span, preserving rests</dd>
  <dt>.degradeBy(p)</dt><dd>drop events with probability p (0–1)</dd>
  <dt>.every(n, f)</dt><dd>apply f on the first cycle and every n cycles after that</dd>
</dl>
<p class="cheat-note"><code>.fast(n)</code> and <code>.slow(n)</code> take positive integers or representable decimal factors. For example, <code>.fast(1.5)</code> is 1.5× faster and <code>.slow(0.5)</code> halves the duration. These factors also work inside callbacks. The cycle interval in <code>.every(n, f)</code> must be a positive integer.</p>
<p><code>s("bd hh sd hh").every(4, rev())</code></p>
<p><code>s("bd hh sd hh").every(4, fast(2).gain(0.5))</code></p>
<p><code>s("bd ~ [cp hh] sd").iter(4)</code></p>
<p><code>s("hh*8").degradeBy(0.5).loopCycle(3)</code></p>
<p><code>s("hh*8").degradeBy(0.5).loopCycle(5, 2)</code></p>
<p><code>note("C4 E4 G4 A4").scramble(4, 0.5)</code></p>
<p><code>note("C4 E4 G4 A4").scramble(4, 0.5, 2).loopCycle(4)</code></p>
<p><code>s("bd ~ sd [hh hh]").every(4, ply(2))</code></p>
<p><code>note("C4 E4 G4").late(1/8)</code></p>
<p class="cheat-note"><code>.iter(n)</code> and <code>.ply(n)</code> take a positive integer <code>n</code> and also work inside <code>.every()</code> and <code>.jux()</code>. In songs, <code>.iter(n)</code> resets its cycle origin on each section occurrence and keeps notes that cross the wrap point intact without duplicate attacks.</p>
<p class="cheat-note"><code>.scramble(n, p?, seed?)</code> picks each of <code>n</code> slots independently with replacement, so a slot can repeat or be skipped. Jumping into the middle of a sustaining note produces silence (only notes whose attack starts inside the picked slot are heard). Because the jump sequence depends only on <code>(n, p, seed)</code> and not on the pattern's content, separate layers with the same arguments jump together in lockstep.</p>
<p class="cheat-note">For <code>every</code> and <code>jux</code>, write the first transform without a leading dot and include its parentheses, even for <code>rev()</code>. Chain more transforms with dots. The second example plays twice as fast at half gain on cycles 1, 5, 9 and so on.</p>
<h2 id="inside-quoted-notation">Inside quoted notation</h2>
<dl>
  <dt>a b c</dt><dd>sequence in one cycle; newlines also separate items</dd>
  <dt>~</dt><dd>rest: reserve one sequence step without emitting an event</dd>
  <dt>[a b]</dt><dd>subdivide a step</dd>
  <dt>a@2</dt><dd>relative duration weight; omitted weights are 1</dd>
  <dt>a, b</dt><dd>play together</dd>
  <dt>{C3,Eb3,G3} / {48,51,55}</dt><dd>one explicit chord atom with absolute pitches (note names with explicit octaves, or MIDI integers 0–127), strictly ascending and comma-separated without spaces</dd>
  <dt>a*2</dt><dd>repeat 2× faster within the step</dd>
  <dt>a/2</dt><dd>stretch 2× slower; in a sequence, the step plays its next part each cycle</dd>
  <dt>a?</dt><dd>50% chance to drop</dd>
  <dt>a(3,8)</dt><dd>3 hits across 8 steps; a(3,8,1) adds rotation</dd>
</dl>
<p><code>$: s("bd ~ sd ~")<br>$: note("C3 ~ Eb3 ~").gate(0.35)</code></p>
<p class="cheat-note">An unweighted <code>~</code> occupies the same share of the cycle as an unweighted sounding atom; duration weights make either share proportional to its weight. Replacing an atom with a rest preserves onsets. Changing its weight can move subsequent onsets; gate shortens only the sounding part without moving them. Hear rests and gates in <strong>Space in the groove</strong>.</p>
<p class="cheat-note"><code>@n</code> gives an atom, rest, chord, or group a relative integer duration; omitted weights count as 1. For example, <code>note("C4@2 Eb4 F4")</code> divides one cycle into four units: C4 lasts 1/2, Eb4 1/4, and F4 1/4. Weights must be 1–16 and a sequence containing a weight may total at most 256 units, keeping exact rational event boundaries bounded. Unweighted sequences retain their existing equal-slot timing.</p>

<h2>Combine patterns</h2>
<dl>
  <dt>let a = p;</dt><dd>name a reusable pattern; define it before use</dd>
  <dt>a + b + c</dt><dd>overlay layers in left-to-right order; duplicates are preserved</dd>
  <dt>stack(a, b)</dt><dd>the explicit form of a + b</dd>
  <dt>a + b.fast(2)</dt><dd>speed up only b; method chains bind before +</dd>
  <dt>(a + b).fast(2)</dt><dd>speed up both layers; parentheses group the expression</dd>
  <dt>a<br>b</dt><dd>overlay top-level pattern lines; each layer may continue over multiple lines with <code>.method(...)</code> or <code>+</code></dd>
  <dt>$: a<br>$: b</dt><dd>explicit Strudel-style top-level layers; <code>$:</code> is optional and can be mixed with bare lines</dd>
  <dt>.jux(f)</dt><dd>original left, transformed copy right</dd>
  <dt>.off(offset, f)</dt><dd>layer transformed copy f delayed by offset cycles</dd>
  <dt>.superimpose(f)</dt><dd>layer transformed copy f on top of the original</dd>
</dl>
<p><code>note("C4 E4 G4").jux(rev())</code></p>
<p><code>note("C4 E4 G4").off(1/8, transpose(7))</code></p>
<p><code>note("C4 E4 G4").superimpose(rev())</code></p>
<p class="cheat-note">The left channel plays C, E, G while the right plays G, E, C.</p>
<p><code>s("bd") + s("hh").fast(2)</code></p>
<p><code>(s("bd") + s("hh")).fast(2)</code></p>
<p class="cheat-note">Hear the difference in the <strong>Grouping A/B</strong> example. Grouping also works with slow, rev, and other method chains.</p>
<p class="cheat-note">Top-level pattern lines separated by newlines overlay automatically, matching <code>$:</code>, <code>+</code>, and <code>stack(...)</code>; expressions on the same line still require <code>+</code> or <code>stack(...)</code>. <code>+</code> also works in named definitions, <code>$:</code> lines, and song sections. Inside quoted notation, use commas to overlay items.</p>
<p class="cheat-note">Define names with <code>let</code> before using them and keep them stable during live edits. Overlay adds events, not their control values.</p>

<h2 id="song-placement">Song structure</h2>
<dl>
  <dt>song(…)</dt><dd>sections and their playback order</dd>
  <dt>section("a", n, p)</dt><dd>name a section lasting n cycles</dd>
  <dt>part("id", "a")</dt><dd>append after the latest end of all preceding parts; use a unique part id</dd>
  <dt>part("id", "a", 8)</dt><dd>place the part at absolute cycle 8; overlapping parts play together</dd>
  <dt>part_id("id", "label", "a")</dt><dd>keep a stable id separate from its display label; optional start as the fourth argument</dd>
  <dt>fill("gap", "a")</dt><dd>fill uncovered time between parts with section a</dd>
  <dt>bpm(n)</dt><dd>tempo inside song(); editable while playing</dd>
</dl>
<p class="cheat-note">Separate calls with commas. Section lengths and explicit starts accept integers or fractions such as <code>3/2</code>; section lengths must be positive and starts must not be negative. Pattern expressions inside sections support <code>+</code> and parentheses.</p>
<p class="cheat-note">The editor accepts patterns and <code>song(...)</code> without a mode selector. Set tempo with <code>bpm(96);</code> before the pattern or song (or <code>bpm(96)</code> inside <code>song(...)</code>), shared delay with <code>delay(0.75, 1, 0.65, 0.5);</code>, and master bus dynamics with <code>master(0.35, 0.45);</code> before the pattern or song. Declare each at most once; there is no separate header BPM control.</p>
<!-- LIVE_SYNTAX_REFERENCE_END -->

## Additional notation examples

```mini
s("bd(3,8), hh*16?, sd(2,8,2)")
s("[bd sd]*2 hh")
note("60(3,8) 64(2,8,2) 67(3,8)").slow(4)
note("C4(3,8) E4(2,8,2) G4(3,8)").slow(4)
chord("C Am F G7").slow(2)
s("bd ~ sd ~")
note("C3 ~ C3 Eb3 ~ G2 Bb2 ~").gate(0.35)
note("C3 E3 G3").gain(0.6).lpf(1800, 2).hpf(80)
s("hh*16").gain("1 0.4 0.7 0.4")
note("C2").slow(4).lpf(saw.range(200, 4000).slow(4)).pan(sine.slow(2))
```

`note(...)` accepts names such as `C4`, `F#3`, `Bb`, and `C-1` (MIDI 0 through
`G9` = MIDI 127; octaves are `-1` or one digit `0`–`9`, defaulting to `4`, with
no zero-prefixed octaves such as `C04` or `C07`). Note names whose MIDI pitch leaves 0–127,
such as `C10`, `C-2`, or `B#9`, are parse errors. `chord(...)` supports three first-class chord representations that can be mixed
freely in the same pattern:

1. **Named chord symbols** express harmonic intent (`Cm9`, `Abmaj7#11`,
   `G7b9#5`, `Cm6add9`, `Cmaj7no5`, `Fmaj7/C`).
2. **Explicit note-name voicings** express exact absolute pitches in readable
   spelling (`{C3,Eb3,G3,Bb3,D4}`), with an explicit octave required on every
   pitch (`C-1` through `G9`).
3. **Explicit MIDI-number voicings** express exact absolute pitches as integers
   (`{48,51,55,58,62}`), ideal for algorithmic generation, hardware interchange,
   and exact regression scores.

Named-pitch and numeric brace atoms representing the same pitches emit identical
MIDI notes and exact rational event spans, without inferring a harmonic root.
Braces must contain one or more unique pitches from MIDI 0 through 127 in
strictly ascending order with no spaces, and entries may freely mix explicit
note names and MIDI integers (`{48,Eb3,G3}`), while omitting octaves like
`{C,E,G}` is a parse error (the parser never sorts or repairs sets). An
explicit set is one chord atom, so weights, repeats, Euclidean rhythms, `/n`
stretches, and grouping apply to all its voices together.

Named chords use compact, unparenthesized, colon-free syntax:
`<root><accidental?><quality?><modifier*></bass?>`.

- **Base qualities**: plain triad (`C`), `m` (`min`), `dim`, `aug` (`+`),
  `sus2`, `sus4`, `6`, `m6`, `7`, `maj7` (`M7`), `m7` (`min7`), `mMaj7`
  (`mM7`), `m7b5` (`ø`, `ø7`), `dim7`, `aug7` (`+7`), `7sus4`, `add9`, `9`,
  `maj9` (`M9`), `m9` (`min9`), `mMaj9` (`mM9`), `11`, `maj11` (`M11`), `m11`
  (`min11`), `13`, `maj13` (`M13`), and `m13` (`min13`). Eleventh qualities stack
  up through the 11th (`1 3/b3 5 7/b7 9 11`); thirteenth qualities omit the
  natural 11th by default (`1 3/b3 5 7/b7 9 13`).
- **Alterations** (`b5`, `#5`, `b9`, `#9`, `#11`, `b13`): `b5` and `#5` replace
  the perfect 5th; `b9` and `#9` add to triads/6ths/7ths or replace the implicit
  9th on 11th/13th chords; `#11` adds an augmented 11th without implying a 9th
  (`Abmaj7#11` = Ab C Eb G D); `b13` adds a minor 13th while keeping the 5th.
  Alterations require a non-empty quality so root accidentals like `F#5`,
  `Bb5`, `Eb9`, and `C#11` remain unambiguous.
- **Additions** (`add2`, `add4`, `add9`, `add11`, `add13`): add the named
  degree without implying lower extensions (`add9` adds a 9th without a 7th,
  unlike `9`; `Cm6add9` = C Eb G A D; `Cadd9add11` = C E G D F).
- **Omissions** (`no3`, `no5`): remove the 3rd or perfect 5th (`Cmaj7no5` =
  C E B). Modifiers may be written in any non-conflicting order (`G7b9#5` and
  `G7#5b9` normalize to the same chord). Duplicate, contradictory, or
  pitch-class-colliding modifiers (`G7#5no5`, `G7b9b9`, `C9b9`, `Cm7#9`,
  `C7#5b13`, `Csus4no3`) are parse errors.
- **Slash bass** (`/<pitch-class>`): supports both chord-tone (`Fmaj7/C`,
  `Cm9/G`) and non-chord-tone (`G/C`, `Cm9/F`) basses without changing the
  harmonic root. In default voicing, a slash bass different from the root is
  placed at the highest pitch of that pitch class strictly below the root. A
  slash followed by a pitch letter is parsed as a slash bass; a slash followed
  by digits remains the `/n` step slowdown, so `Cm9/2` slows `Cm9` and
  `Cm9/G/2` slows `Cm9/G`.
- **Register and accidentals**: named chords use standard chord symbols only
  and voice in octave 4 by default (`C` starts at C4 = MIDI 60); use explicit
  brace voicings (`{C3,Eb3,G3}`, `{48,51,55}`, or mixed `{48,Eb3,G3}`) or
  voicing/octave transforms to choose another register. Accidentals precede
  the quality (`C#sus4`, `Dbsus4`, double accidentals); the `s` in
  `sus2`/`sus4` is not consumed as a sharp.
- **Deliberately unsupported**: trailing octave suffixes on named chords
  (`Dm3`, `C07`, `Cm93/G`), parenthesized modifiers (`Abmaj7(#11)`,
  `G7(b9,#5)` — parentheses belong to Euclidean rhythms), colon modifiers
  (`Abmaj7:#11`), bass octaves (`Cm9/G2`), and arbitrary jazz dialects (`alt`,
  polychords) are rejected as parse errors. Note that `C6/9` is parsed in Mini
  as `C6` slowed by `/9` (step slowdown), not as a 6/9 chord — write `C6add9`
  or `Cm6add9` instead.

## Random drops

`.degradeBy(p)` and `a?` are deterministic: the same source drops the same
events on every run. The seed comes from the transformed expression's
musical content, not from where it is written, so naming it with `let`,
reordering a stack, or editing another part of the source keeps its drops.
Two identical expressions therefore drop the same events. Each `?` within one
quoted string also counts its order there, so `"bd? bd?"` drops its steps
independently. The seed never depends on `p`: raising `p` drops a superset.

## Source identity

Parentheses group expressions without adding a source node. Regrouping a raw
overlay preserves known material content and playback clocks; source ancestry
still reflects the authored grouping. See [Pattern algebra](pattern-algebra.md)
for the distinction between material content and source identity.

## Authoring structure

`mini.project_notation_nodes(kind, content)` parses the content **inside** quotes
with the production notation parser. `kind` is `note`, `sound`, or `chord`.
Its JSON result contains `roots`, recursive `nodes`, and the bounded `span`.
Node `from`, `baseTo`, and `end` offsets count UTF-16 code units relative to that
content: `baseTo` excludes postfixes, while `end` includes them. Explicit chord
atoms use the complete brace token as their core span; all compiled chord voices
and repeats retain that single source atom. Nodes retain parents, children,
relative weights, and ordered modifier spans.

The main-thread `browser_authoring.project_notation` export adds compiled
`events` with source-node indices, start/end cycle positions, and pitches.
Exact event origins link repeated events and chord voices back to the same
written atom. Rests remain selectable source nodes without fabricated events.
The projection covers the quoted notation, not outer expression transforms,
arrangements, or the accepted playback state.

Projection has independent source/depth/node and query-work bounds, with at
most 256 emitted events over a window of at most 16 cycles. Explicit chord
voices count individually toward the same event bound, which counts the events
the projection query returns. Before querying, it checks the query cost the
notation's pattern document carries for its zero-aligned, whole-cycle window
against the player's work, call-depth and exact-time limits; it does not weaken
runtime admission for arbitrary playback queries. Projection errors disable
unsafe graphical edits without preventing ordinary text editing.

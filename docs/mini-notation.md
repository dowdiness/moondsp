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

- [A beep and an echo](../examples/instruments/beep.mini),
  [five sounds](../examples/instruments/five.mini),
  [a guitar and a kalimba](../examples/instruments/plucked.mini) and
  [sounds after a phrase](../examples/instruments/echoes.mini) define their own
  sounds above the score, in the [sound notation](sound-notation.md).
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
The tests of `cli/check` play these scores and the fenced Mini examples below,
skipping inline fragments in explanatory text.

A table after `<!-- vocabulary: … -->` is made from the vocabulary in
`mini/vocabulary.mbt`, as the command line's help and the editor's completion are.
Change its words there, then run `moon test --target native cli/check --update`.

<!-- LIVE_SYNTAX_REFERENCE_START -->
<h2 id="top-level-forms">Sounds</h2>
<!-- vocabulary: note chord s silence .s .transpose -->
<dl>
  <dt>note("notes")</dt><dd>play pitches (melody, bass line): note names or MIDI numbers</dd>
  <dt>chord("chords")</dt><dd>play chords by name (harmony)</dd>
  <dt>s("sounds")</dt><dd>play drums, instruments and samples by name, each at its own pitch</dd>
  <dt>silence()</dt><dd>play nothing (rest, pause)</dd>
  <dt>.s("sounds")</dt><dd>choose what plays the notes before it (instrument, sound, sample)</dd>
  <dt>.transpose(n)</dt><dd>move the pitch by whole semitones, down if negative; an octave is 12</dd>
</dl>
<p><code>let hook = note("B4 D5 A5@4 F#5 G5"); let harmony = chord("Gmaj7 Aadd9").range("F#3 B4").voiceLead().slow(2); hook.transpose(3).s("piano_c6") + harmony.transpose(3).s("pad")</code></p>
<p class="cheat-note">Drums:</p>
<!-- vocabulary: bd sd hh oh cp boom tom rim cowbell shaker crash -->
<dl class="names">
  <dt>bd</dt><dd>kick drum</dd>
  <dt>sd</dt><dd>snare drum</dd>
  <dt>hh</dt><dd>closed hi-hat</dd>
  <dt>oh</dt><dd>open hi-hat</dd>
  <dt>cp</dt><dd>hand clap</dd>
  <dt>boom</dt><dd>long, deep kick that plays notes</dd>
  <dt>tom</dt><dd>tom drum that plays notes</dd>
  <dt>rim</dt><dd>rim shot</dd>
  <dt>cowbell</dt><dd>cowbell</dd>
  <dt>shaker</dt><dd>shaker</dd>
  <dt>crash</dt><dd>crash cymbal</dd>
</dl>
<p class="cheat-note">Instruments; a note plays <code>triangle</code> unless <code>.s</code> says otherwise:</p>
<!-- vocabulary: triangle bass pad pluck sawtooth epiano organ marimba bell glass harp strings brass flute lead sub acid -->
<dl class="names">
  <dt>triangle</dt><dd>soft triangle tone</dd>
  <dt>bass</dt><dd>bass line</dd>
  <dt>pad</dt><dd>slow-swelling pad</dd>
  <dt>pluck</dt><dd>short plucked note</dd>
  <dt>sawtooth</dt><dd>bright sawtooth lead</dd>
  <dt>epiano</dt><dd>electric piano</dd>
  <dt>organ</dt><dd>drawbar organ</dd>
  <dt>marimba</dt><dd>wooden bars</dd>
  <dt>bell</dt><dd>bright bell that rings</dd>
  <dt>glass</dt><dd>struck glass</dd>
  <dt>harp</dt><dd>plucked string that rings</dd>
  <dt>strings</dt><dd>slow string section</dd>
  <dt>brass</dt><dd>brass section</dd>
  <dt>flute</dt><dd>breathy flute</dd>
  <dt>lead</dt><dd>bright square lead</dd>
  <dt>sub</dt><dd>deep, pure bass</dd>
  <dt>acid</dt><dd>squelching bass</dd>
</dl>
<p class="cheat-note"><code>.s("bass pad")</code> chooses the sound per step, as quoted notation does everywhere, and takes any sound, samples too. Each note takes the instrument at its onset and keeps it while it sounds. <code>s("bass")</code>, <code>s("sub")</code>, <code>s("acid")</code> and <code>s("boom")</code> play C2, <code>s("tom")</code> plays A2, a sample plays the pitch it was recorded at, and every other instrument plays C4. <code>.s("…")</code> after it keeps that pitch and replaces the sound. The built-in drums sound the same at any pitch, except <code>boom</code>, <code>tom</code> and <code>crash</code>. <code>.transpose()</code> shifts notes, finished chord voicings and sounds played by name.</p>
<p class="cheat-note">Notes: <code>C4</code> = MIDI 60 (<code>C-1</code> = 0 through <code>G9</code> = 127). Use <code>#</code> or <code>b</code> for accidentals; octave defaults to 4.</p>
<p class="cheat-note">Chords: <code>C</code> major, <code>Cm</code> minor; also <code>7</code>, <code>maj7</code>, <code>m7</code>, <code>dim</code>, <code>aug</code>, <code>sus2</code>, <code>sus4</code>, <code>6</code>, <code>m6</code>, <code>add9</code>, <code>9</code>, <code>maj9</code>, <code>m9</code>, <code>mMaj9</code>, <code>11</code>, <code>m11</code>, <code>13</code>, <code>maj13</code>, <code>m13</code>. Append compact modifiers (<code>b5</code>, <code>#5</code>, <code>b9</code>, <code>#9</code>, <code>#11</code>, <code>b13</code>, <code>add9</code>, <code>add11</code>, <code>add13</code>, <code>no3</code>, <code>no5</code>) and slash bass (<code>Fmaj7/C</code>, <code>Cm9/G/2</code>) without parentheses or colons. Write exact voicings as note names with octaves (<code>{C3,Eb3,G3,Bb3,D4}</code>) or MIDI integers (<code>{48,51,55,58,62}</code>), strictly ascending with no spaces, and mix all three freely in one pattern. In <code>chord("C+7")</code>, the quoted <code>+</code> is part of the chord name, not an overlay.</p>

<h2 id="chord-voicing">Chord voicing</h2>
<!-- vocabulary: .range .spacing .top .bass .rootless .voiceLead .arp .bassline -->
<dl>
  <dt>.range("bounds")</dt><dd>after chord(...): keep its notes between two pitches, as in "C3 C5" (register)</dd>
  <dt>.spacing("spacing")</dt><dd>after chord(...): "close" keeps its notes together, "drop2" opens them (voicing, tight, spread, wide)</dd>
  <dt>.top("pitch")</dt><dd>after chord(...): its highest note, a pitch, or a note name for any octave (melody)</dd>
  <dt>.bass("bass")</dt><dd>after chord(...): its lowest note, "root" or a note name without an octave (inversion)</dd>
  <dt>.rootless()</dt><dd>after chord(...): omit the chord root from upper voicings when 4+ tones are present (jazz, spread, bass)</dd>
  <dt>.voiceLead("mode"?)</dt><dd>after chord(...): move its notes as little as possible, "nearest", or keep shared ones, "common" (smooth)</dd>
  <dt>.arp("indices"?)</dt><dd>after chord(...): arpeggiate resolved chord voicings in order or by 0-based index pattern (arpeggio, broken)</dd>
  <dt>.bassline("bounds"?)</dt><dd>after chord(...): project a smooth root or slash bassline from the progression (bass, root)</dd>
</dl>
<p><code>chord("Cm9 Bmaj9 Bbmaj9 Abmaj7#11").range("C3 D5").voiceLead().slow(4)</code></p>
<p class="cheat-note">Voicing methods must come right after <code>chord("…")</code>, a <code>let</code> binding of one, or another voicing method, and are resolved at compile time. With any of them, a chord stays from <code>C3</code> to <code>C5</code>, ends included, unless <code>.range()</code> says otherwise. The spacing is <code>"close"</code> unless you write <code>"drop2"</code>, and <code>.voiceLead()</code> means <code>"nearest"</code>. <code>.top("D4")</code> asks for that pitch, and <code>.top("D")</code> for a D in any octave. Explicit <code>{…}</code> voicings are validated against <code>.range()</code>, <code>.top()</code>, and pitch-class <code>.bass()</code> without being revoiced. <code>.rootless()</code> omits the root from the chord voicing. <code>.arp("0 1 2 3")</code> projects each chord voicing into a single-note arpeggio (indices wrap across octaves; use <code>~</code> for rests), and <code>.bassline("E1 G2")</code> projects each step's bass pitch class into a voice-led bassline (defaults to <code>E1 G2</code>). <code>.arp()</code> and <code>.bassline()</code> return a note pattern, so bind a voiced progression with <code>let</code> to derive chords, arpeggio, and bassline from one source.</p>

<h2 id="samples">Samples</h2>
<p class="cheat-note">Live and the CLI keep mono and stereo WAV or FLAC recordings in their original layout by default. Omitting <code>channels</code> means <code>"channels":"preserve"</code>. To average stereo channels, import a manifest such as <code>{"samples":[{"name":"forest","file":"forest.wav","root":"C4","channels":"mono"}]}</code>. Live keeps this choice when you reconnect or replace the file. Stereo <code>.pan(0)</code> keeps both channels at unity. Moving left or right fades only the opposite channel. Mono keeps equal-power pan.</p>
<p class="cheat-note">In Live, open Sounds → Local samples, choose a WAV or FLAC, enter <code>breath</code> and root <code>A4</code>, then Add. Prepared means you can preview it. Press Play to load it into the engine. Loaded confirms installation. A refused replacement keeps the previous sound. Try <code>s("bd breath hh breath")</code> or <code>note("A4 A5").s("breath") + s("piano_c4")</code>. Export the manifest separately from the score. After reloading, import the manifest and reconnect each local file. The command line reads the same JSON when it is named <code>samples.json</code> and lies beside the score.</p>
<p class="cheat-note"><code>s("piano_c4")</code> plays a sample at the pitch it was recorded at. <code>note("C4 E4").s("piano_c4")</code> plays it at each note's pitch, faster or slower than it was recorded.</p>
<!-- vocabulary: piano_c2 piano_c4 piano_c6 upright_a4 mbira_e3 mbira_b4 mbira_fs5 kalimba_cs5 kalimba_g5 ping burst -->
<dl class="names">
  <dt>piano_c2</dt><dd>grand piano, C2</dd>
  <dt>piano_c4</dt><dd>grand piano, C4</dd>
  <dt>piano_c6</dt><dd>grand piano, C6</dd>
  <dt>upright_a4</dt><dd>upright piano, A4</dd>
  <dt>mbira_e3</dt><dd>mbira, E3</dd>
  <dt>mbira_b4</dt><dd>mbira, B4</dd>
  <dt>mbira_fs5</dt><dd>mbira, F#5</dd>
  <dt>kalimba_cs5</dt><dd>kalimba, C#5</dd>
  <dt>kalimba_g5</dt><dd>kalimba, G5</dd>
  <dt>ping</dt><dd>decaying sine ping</dd>
  <dt>burst</dt><dd>short noise burst</dd>
</dl>
<p class="cheat-note">Each factory recording's name ends in its root note; <code>s</code> is a sharp, so <code>mbira_fs5</code> is F#5. <code>ping</code> is an A4. A note far from that root sounds less like the instrument, so pick the sample nearest your notes. Built-in sounds are not equally loud: level them by ear with <code>.gain</code>. The factory recordings come from the Versilian Community Sample Library (CC0). A sample plays silence until it has loaded; the status line below the editor names samples still loading and any that failed.</p>
<!-- vocabulary: .begin .end .speed -->
<dl>
  <dt>.begin(value)</dt><dd>start a sample at this part of its length (cut, trim, skip), from 0 to 1</dd>
  <dt>.end(value)</dt><dd>stop a sample at this part of its length (cut, trim, shorten), from 0 to 1</dd>
  <dt>.speed(value)</dt><dd>play a sample this many times as fast, and so higher; negative plays it backwards (reverse, rate)</dd>
</dl>
<p><code>s("piano_c4*4").begin("0 0.25 0.5 0.75").end(0.5)<br>s("kalimba_g5(3,8)").speed(-1).end(0.22)<br>note("C4").s("mbira_b4").speed(sine.range(0.5, 2))</code></p>
<p class="cheat-note">These three controls take a number, a pattern, or a signal. Without them, a sample plays from 0 to 1 at speed 1. Speed 2 is an octave up. <code>begin</code> and <code>end</code> are fixed when a sample starts; <code>speed</code> follows its value while the sample sounds. When <code>begin</code> is not below <code>end</code>, the sample plays nothing. Forward playback starts at <code>begin</code>; backward playback starts at the <code>end</code> side of the slice. <code>speed</code> multiplies the note's transposition.</p>
<p class="cheat-note">A short reversed note can finish while it is still playing the quiet tail of the recording. Moving <code>.end()</code> earlier skips that tail. In the kalimba example, <code>.end(0.22)</code> keeps the first 22% of the recording. Choose the boundary for your sample and phrase, or leave <code>.end()</code> unset to reverse from the recording's end.</p>

<!-- vocabulary: .slice .loopAt -->
<dl>
  <dt>.slice(n, "indices")</dt><dd>cut a sample into n equal pieces and play them by number, from 0 (chop)</dd>
  <dt>.loopAt(cycles)</dt><dd>fit a sample to this many cycles (stretch, break, tempo)</dd>
</dl>
<p><code>s("ping").slice(4, "0 ~ [1 2] 3")</code></p>
<p class="cheat-note">The index pattern sets the rhythm. Play the first quarter, rest for one beat, play slices 1 and 2 on the third beat, then play slice 3. Append <code>.rev()</code> to reverse the order of events in the cycle, or <code>.speed(-1)</code> to play each slice backwards.</p>
<p><code>s("ping").loopAt(2)</code></p>
<p class="cheat-note"><code>.loopAt(cycles)</code> takes any number above 0 and makes the pattern that many times as long too. At 120 BPM two cycles last four seconds. The ping plays more slowly and sounds lower. Adding <code>.speed(2)</code> doubles the fitted rate, so the recording ends after two seconds and the next trigger still comes at four seconds.</p>
<p><code>s("ping").slice(4, "0 1 2 3").loopAt(2)</code></p>
<p><code>s("ping").loopAt(2).slice(4, "0 1 2 3")</code></p>
<p class="cheat-note">Try these lines separately. In the first, <code>.loopAt(2)</code> stretches the four triggers across two cycles, one per second at 120 BPM. In the second, the final <code>.slice()</code> supplies four triggers per cycle, one every half second. Both use the same fitted playback rate.</p>

<h2 id="method-chains">Sound shape</h2>
<p class="cheat-note">Shape any sound—notes, chords, samples, and drums—with filters, and most of them with envelopes: LPF softens high frequencies, HPF clears low frequencies, and the optional second argument emphasizes the cutoff frequency.</p>
<!-- vocabulary: .pan .room .delay .duck .attack .hold .decay .sustain .release .gate .gain .lpf .hpf .vib .param -->
<dl>
  <dt>.pan(value)</dt><dd>stereo position (panning): less than 0 is left, 0 the center, more is right, from -1 to 1</dd>
  <dt>.room(value)</dt><dd>reverb: how much goes to the shared room (space, hall, wet), from 0 to 1</dd>
  <dt>.delay(value)</dt><dd>echo: how much goes to the shared delay (repeats, dub), from 0 to 1</dd>
  <dt>.duck(value)</dt><dd>sidechain: how far each kick (bd) turns it down (pumping, ducking), from 0 to 1</dd>
  <dt>.attack(value)</dt><dd>fade each note in over this many seconds (soft start, swell), from 0 to 3600</dd>
  <dt>.hold(value)</dt><dd>keep each note at full level for this many seconds after its attack, from 0 to 3600</dd>
  <dt>.decay(value)</dt><dd>let each note fall over this many seconds after its attack and hold (pluck), from 0 to 3600</dd>
  <dt>.sustain(value)</dt><dd>the level each note falls to in its decay, from 0 to 1</dd>
  <dt>.release(value)</dt><dd>fade each note out over this many seconds when it ends (tail), from 0 to 3600</dd>
  <dt>.gate(fraction)</dt><dd>how much of its step each note lasts (length, short, staccato, legato), from 0 to 1</dd>
  <dt>.gain(value)</dt><dd>volume (amp, level, velocity, louder, quieter, mute); 1 changes nothing, from 0 up</dd>
  <dt>.lpf(cutoff, resonance?)</dt><dd>low-pass filter: cut the highs above a cutoff frequency in Hz (darker, muffled); resonance, or Q, peaks there</dd>
  <dt>.hpf(cutoff, resonance?)</dt><dd>high-pass filter: cut the lows below a cutoff frequency in Hz (thinner, brighter); resonance, or Q, peaks there</dd>
  <dt>.vib(depth, rate?)</dt><dd>pitch vibrato: wobble each note by depth in semitones, optionally at rate in Hz (default 5.5 Hz)</dd>
  <dt>.param("name", value)</dt><dd>set an input of an instrument by its name</dd>
</dl>
<p><code>s("bd hh*4").lpf(4000).slow(2) +<br>note("E4").slow(4).gain(0.6).lpf(1800, 2).hpf(80).room(0.35)</code></p>
<p class="cheat-note">A cutoff must be above 0. Resonance is the filter Q: it defaults to <code>0.707</code> when omitted and must be from 0.0001 to 1000. Higher values create a stronger peak around the cutoff frequency.</p>
<p class="cheat-note"><code>.room(0)</code> is dry and is the default; <code>.room(1)</code> is the maximum send. Here the drums stay dry and the note sends at 0.35. Both keep their dry signal.</p>
<p class="cheat-note">Envelopes apply to samples and to bd, sd, cp, hh, oh, triangle, bass, pad, pluck, sawtooth, epiano, organ, strings, brass, flute, lead, sub and acid. The other instruments have a shape of their own and refuse them. Each time is in seconds, from 0 to 3600. A note keeps the envelope that it starts with, also when a pattern or a signal changes it while the note sounds.</p>
<p><code>note("E4")<br>&nbsp;&nbsp;.attack(0.01).hold(0.1)<br>&nbsp;&nbsp;.release(0.2)</code></p>
<p class="cheat-note">0.31 seconds total, independent of tempo. Omit hold to follow the pattern's note length. Omitted parts use the sound's defaults; release starts from the current level.</p>
<p><code>note("E4 G4 A4 B4").s("organ")<br>&nbsp;&nbsp;.decay("0.1 0.1 0.1 0.6")<br>&nbsp;&nbsp;.release(0.2)</code></p>
<p class="cheat-note"><code>.decay</code> falls to the <code>.sustain</code> of the score, or else to that of the sound, or else to 0. So <code>.decay(0.1)</code> makes a short, struck note of a held one. Write <code>.sustain(0)</code> too on bass, pad, triangle, sawtooth, brass, flute and lead, which stay at a level of their own. Give each note its own time with a pattern, as with <code>.gain("0.8 0.4")</code>.</p>
<p class="cheat-note"><code>.gate(0.4)</code> keeps every onset in place and scales each note's sounding duration to 40% of its step, leaving the rest silent. <code>.gate(0)</code> is silent; <code>.gate(1)</code> keeps the full step. The gate follows tempo and accepts any decimal from 0 to 1 without affecting exact-time precision. An explicit <code>.hold(value)</code> uses physical seconds instead and overrides the event-derived ending. On samples and most sounds, it also takes the place of the decay and the sustain. On epiano, organ, strings, brass, flute, lead, sub, acid and sounds of your own, the <code>.decay</code> follows it. With a decay, such a note lasts at least for its attack and hold, and longer if its gate is; without one, it ends after them, whatever its gate is.</p>
<p class="cheat-note">Room and delay are shared stereo effects for every part. Delay locks to the active BPM (default 0.75 beats left / 1.0 beat right, feedback 0.42, damping 0.35). Configure the shared delay bus at the top level with <code>delay(left_beats, right_beats?, feedback?, damping?);</code> before a pattern or song (omitting <code>right_beats</code> defaults to <code>left_beats</code>; feedback and damping range from 0 to 0.95). The shared delay buffer has a 2-second maximum length; longer beat values at low BPM are clamped to 2 seconds. Both tails continue across note endings, section changes, <code>silence()</code>, and live edits. Pause freezes playback and effect tails; Play resumes them. Restart clears the room and delay state.</p>
<p class="cheat-note"><code>.duck(0)</code> is off (default); <code>.duck(0.8)</code> ducks a voice by 80% on every <code>bd</code> kick onset, also of an instrument or a sample of your own called <code>bd</code>, and releases smoothly over 160 ms, leaving the kick itself full-scale even when applied to a <code>stack</code>. Shape the shared master bus at the top level with <code>master(drive, compression?);</code> (both 0–1; omitted <code>compression</code> defaults to 0; <code>master(0, 0)</code> is transparent bypass) for soft-knee saturation and bus glue without harsh clipping.</p>
<p class="cheat-note"><code>.gain(value)</code>, <code>.pan(value)</code>, <code>.room(value)</code>, <code>.delay(value)</code>, <code>.duck(value)</code>, <code>.lpf(cutoff, resonance?)</code>, and <code>.hpf(cutoff, resonance?)</code> apply to every sound, including drums (except that the <code>bd</code> kick trigger never self-ducks).</p>
<p class="cheat-note"><code>.param("name", value)</code> sets a control that an instrument of the host or a sound of your own declares. The value is a number, a pattern, or a signal, and is checked against the range that the control declares. Sounds without the control stay as they are, but one written before it must have it. A sound does not count once a later <code>.s</code> always replaces it: <code>.s("loud")</code> and <code>.s("loud,~")</code> do, while <code>.s("loud ~")</code>, <code>.s("loud?")</code> and <code>.s("loud(3,8)")</code> leave room for it. Layers are judged one by one. A sound in a rhythm without hits, such as <code>bell(0,8)</code>, does not count either.</p>

<h2 id="changing-values">Values that change over time</h2>
<p class="cheat-note">Controls such as <code>.gain(value)</code> and <code>.pan(value)</code> take a number, a quoted pattern of numbers such as <code>.gain("0.3 0.8")</code>, or a signal. Quoted notation works as in <code>note("...")</code>, except <code>?</code>. A sounding note follows these changes, including its release. Its envelope does not: <code>.attack</code>, <code>.hold</code>, <code>.decay</code>, <code>.sustain</code> and <code>.release</code> are chosen when a note starts.</p>
<!-- vocabulary: signals sine.range sine.fast sine.slow -->
<dl>
  <dt>ramp</dt><dd>rises from 0 to 1 in the first cycle, then stays at 1</dd>
  <dt>sine</dt><dd>waves between 0 and 1 once a cycle, from the middle</dd>
  <dt>cosine</dt><dd>waves between 0 and 1 once a cycle, from the top</dd>
  <dt>saw</dt><dd>rises from 0 to 1 in each cycle</dd>
  <dt>isaw</dt><dd>falls from 1 to 0 in each cycle</dd>
  <dt>tri</dt><dd>rises from 0 to 1 and falls back in each cycle</dd>
  <dt>square</dt><dd>is 0 in the first half of each cycle and 1 in the second</dd>
  <dt>.range(from, to)</dt><dd>move between these two values in place of 0 and 1 (depth, scale)</dd>
  <dt>.fast(factor)</dt><dd>move this many times as fast (faster)</dd>
  <dt>.slow(factor)</dt><dd>take this many cycles (slower)</dd>
</dl>
<p class="cheat-note">These three methods follow a signal, as in <code>sine.range(0.2, 0.8).slow(4)</code>. The two below follow a pattern, as the others do.</p>
<!-- vocabulary: .fadeIn .fadeOut -->
<dl>
  <dt>.fadeIn(cycles)</dt><dd>fade in: rise from silence over this many cycles</dd>
  <dt>.fadeOut(cycles)</dt><dd>fade out: fall to silence over this many cycles and stay there</dd>
</dl>
<p><code>note("C2").slow(4)<br>&nbsp;&nbsp;.lpf(saw.range(200, 4000).slow(4))<br>&nbsp;&nbsp;.pan(sine)</code></p>
<p class="cheat-note"><code>saw.range(1, 0)</code> falls from 1 to 0. A note starts from the value at its onset, then follows once per audio block. Limits such as room and delay 0–1 apply to every value a pattern or signal can take.</p>
<p><code>note("C3").slow(4).release(2).fadeOut(4)<br>&nbsp;&nbsp;.lpf(ramp.range(200, 4000).slow(4))</code></p>
<p class="cheat-note">The other signals repeat every period. <code>ramp</code> runs once from the start of the section, or outside a song from where the pattern enters (playback, or the live edit that added or changed it), and then keeps its end value, through the release and the following cycles. Reversing a pattern changes event order, not the direction of a ramp. Changing a loop member restarts its ramp at the edit, without rewinding the pattern. A tempo change alone preserves its progress. <code>.fadeIn(cycles)</code> is <code>.gain(ramp.slow(cycles))</code> and <code>.fadeOut(cycles)</code> is <code>.gain(ramp.range(1, 0).slow(cycles))</code>; both multiply any other gain.</p>

<h2>Rhythm</h2>
<p class="cheat-note">One cycle is one bar of four beats. BPM counts beats: at the default 120 BPM, one cycle lasts two seconds, so <code>s("bd hh sd hh")</code> plays quarter notes.</p>
<!-- vocabulary: .fast .slow .late .early .rev .iter .loopCycle .scramble .ply .struct .degradeBy .every -->
<dl>
  <dt>.fast(factor)</dt><dd>play it this many times as fast (faster, speed up, double)</dd>
  <dt>.slow(factor)</dt><dd>stretch it over this many cycles (slower, slow down, half)</dd>
  <dt>.late(offset)</dt><dd>move it later by part of a cycle (shift, nudge, swing)</dd>
  <dt>.early(offset)</dt><dd>move it earlier by part of a cycle (shift, nudge, rush)</dd>
  <dt>.rev()</dt><dd>reverse the order of each cycle (backwards); .speed(-1) reverses a sample itself</dd>
  <dt>.iter(n)</dt><dd>rotate: each cycle starts 1/n further on than the last</dd>
  <dt>.loopCycle(start, cycles?)</dt><dd>repeat one cycle, or several in a row, for ever; the first cycle is 0 (freeze)</dd>
  <dt>.scramble(n, p?, seed?)</dt><dd>shuffle: replace each of n slices of the cycle by a random one, with probability p (1 without it)</dd>
  <dt>.ply(n)</dt><dd>repeat each note n times within its step (roll, ratchet, stutter)</dd>
  <dt>.struct("rhythm")</dt><dd>retrigger a pattern on the hits of a rhythm (gate, mask, rhythm)</dd>
  <dt>.degradeBy(p)</dt><dd>drop notes at random, with probability p from 0 to 1 (thin out, sometimes)</dd>
  <dt>.every(n, f)</dt><dd>do f in the first of every n cycles (variation, sometimes, occasionally)</dd>
</dl>
<p class="cheat-note"><code>.fast(factor)</code> and <code>.slow(factor)</code> take positive integers or representable decimal factors. For example, <code>.fast(1.5)</code> is 1.5× faster and <code>.slow(0.5)</code> halves the duration. These factors also work inside callbacks. Envelope times stay in seconds. The cycle interval in <code>.every(n, f)</code> must be a positive integer.</p>
<p class="cheat-note">The offset of <code>.late</code> and <code>.early</code> is a decimal or an exact fraction, such as <code>0.125</code>, <code>1/8</code> or <code>-1/3</code>. <code>.early(1/8)</code> is <code>.late(-1/8)</code>.</p>
<p><code>s("bd hh sd hh").every(4, rev())</code></p>
<p><code>s("bd hh sd hh").every(4, fast(2).gain(0.5))</code></p>
<p><code>s("bd ~ [cp hh] sd").iter(4)</code></p>
<p><code>s("hh*8").degradeBy(0.5).loopCycle(3)</code></p>
<p><code>s("hh*8").degradeBy(0.5).loopCycle(5, 2)</code></p>
<p><code>note("C4 E4 G4 A4").scramble(4, 0.5)</code></p>
<p><code>note("C4 E4 G4 A4").scramble(4, 0.5, 2).loopCycle(4)</code></p>
<p><code>s("bd ~ sd [hh hh]").every(4, ply(2))</code></p>
<p><code>note("C4 E4 G4").late(1/8)</code></p>
<p><code>chord("C Am F G").struct("t ~ t [t ~]")</code></p>
<p><code>note("C4 E4 G4 B4").struct("t(3,8)")</code></p>
<p class="cheat-note"><code>.struct("rhythm")</code> retriggers a pattern on each hit of <code>rhythm</code>: at every hit onset it samples whatever is sounding in the base pattern at that moment and gives it the hit's duration (so steps of the base pattern without a hit are skipped — e.g. <code>note("C4 E4 G4 B4").struct("t(3,8)")</code> plays C4, E4, B4). Trigger steps are <code>t</code>, <code>true</code>, <code>1</code>, or <code>x</code>; rests are <code>~</code>, <code>f</code>, <code>false</code>, or <code>0</code>; and <code>-</code> ties (extends) the preceding plain step by one slot (so <code>"t - - t - - t -"</code> is a sustained tresillo). A <code>-</code> cannot start a layer or follow a group (<code>[...]</code> or <code>&lt;...&gt;</code>), a modifier (<code>(3,8)</code>, <code>*2</code>, <code>/2</code>, <code>?</code>), or a weight (<code>@n</code>); use <code>@n</code> to stretch a group or modified step. All mini-notation rhythm syntax works inside <code>.struct()</code>, including Euclidean rhythms (<code>t(3,8)</code>), subdivisions, repeats, weights, stacks, and <code>?</code>.</p>
<p class="cheat-note"><code>.iter(n)</code> and <code>.ply(n)</code> take a positive integer <code>n</code> and also work inside <code>.every()</code> and <code>.jux()</code>. In songs, <code>.iter(n)</code> resets its cycle origin on each section occurrence and keeps notes that cross the wrap point intact without duplicate attacks.</p>
<p class="cheat-note"><code>.scramble(n, p?, seed?)</code> picks each of <code>n</code> slots independently with replacement, so a slot can repeat or be skipped. Without one, the seed is 0. Jumping into the middle of a sustaining note produces silence (only notes whose attack starts inside the picked slot are heard). Because the jump sequence depends only on <code>(n, p, seed)</code> and not on the pattern's content, separate layers with the same arguments jump together in lockstep.</p>
<p class="cheat-note">For <code>every</code> and <code>jux</code>, write the first transform without a leading dot and include its parentheses, even for <code>rev()</code>. Chain more transforms with dots. The second example plays twice as fast at half gain on cycles 1, 5, 9 and so on.</p>
<h2 id="inside-quoted-notation">Inside quoted notation</h2>
<!-- vocabulary: marks -->
<dl>
  <dt>bd sd</dt><dd>one after the other: the steps share the cycle evenly</dd>
  <dt>~</dt><dd>a rest</dd>
  <dt>[bd sd]</dt><dd>several steps in the time of one</dd>
  <dt>&lt;bd sd&gt;</dt><dd>one step per cycle, in turn</dd>
  <dt>bd, hh*4</dt><dd>at the same time</dd>
  <dt>bd*2</dt><dd>play it 2 times within its step</dd>
  <dt>bd/2</dt><dd>stretch it over 2 cycles</dd>
  <dt>bd@3 sd</dt><dd>make this step 3 times as long as the others</dd>
  <dt>bd?</dt><dd>drop it at random, half of the time</dd>
  <dt>bd(3,8)</dt><dd>3 hits spread over 8 steps; (3,8,2) starts 2 steps into them</dd>
  <dt>{C3,Eb3,G3}</dt><dd>in chord: exactly these notes</dd>
</dl>
<p><code>$: s("bd ~ sd ~")<br>$: note("C3 ~ Eb3 ~").gate(0.35)</code></p>
<p class="cheat-note">New lines separate steps as spaces do. With <code>/2</code>, a step plays its next part each cycle.</p>
<p class="cheat-note"><code>&lt;C4 E4 G4&gt;</code> plays one step per cycle: C4, then E4, then G4, then C4 again. Inside it, <code>@n</code> is a number of cycles, so <code>&lt;C4@3 E4&gt;</code> holds C4 for three cycles and lasts four. A group with <code>@3</code> is stretched over three cycles, not played three times. A step that is itself in <code>&lt;…&gt;</code> counts its own turns: <code>&lt;C4 &lt;E4 G4&gt;&gt;</code> plays C4 E4 C4 G4. With commas, each part takes turns at its own length.</p>
<p><code>s("bd &lt;sd [sd sd]&gt; bd &lt;sd cp&gt;")<br>chord("&lt;C Am F G7&gt;").voiceLead().s("pad")</code></p>
<p class="cheat-note">An unweighted <code>~</code> occupies the same share of the cycle as an unweighted sounding atom; duration weights make either share proportional to its weight. Replacing an atom with a rest preserves onsets. Changing its weight can move subsequent onsets; gate shortens only the sounding part without moving them. Hear rests and gates in <strong>Space in the groove</strong>.</p>
<p class="cheat-note"><code>@n</code> gives an atom, rest, chord, or group a relative integer duration; omitted weights count as 1. For example, <code>note("C4@2 Eb4 F4")</code> divides one cycle into four units: C4 lasts 1/2, Eb4 1/4, and F4 1/4. A weight is 1–16. However many steps there are, their weights have no limit together.</p>

<h2>Combine patterns</h2>
<dl>
  <dt>let a = p;</dt><dd>name a reusable pattern; define it before use</dd>
  <dt>a + b + c</dt><dd>overlay layers in left-to-right order; duplicates are preserved</dd>
  <dt>a + b.fast(2)</dt><dd>speed up only b; method chains bind before +</dd>
  <dt>(a + b).fast(2)</dt><dd>speed up both layers; parentheses group the expression</dd>
  <dt>a<br>b</dt><dd>overlay top-level pattern lines; each layer may continue over multiple lines with <code>.method(...)</code> or <code>+</code></dd>
  <dt>$: a<br>$: b</dt><dd>explicit Strudel-style top-level layers; <code>$:</code> is optional and can be mixed with bare lines</dd>
</dl>
<!-- vocabulary: stack cat .jux .off .superimpose -->
<dl>
  <dt>stack(pattern, …)</dt><dd>play patterns together, as a + b does (layers)</dd>
  <dt>cat(pattern, …)</dt><dd>play patterns in turn, one cycle each, or as many as the number before one says (fill, phrase, arrangement)</dd>
  <dt>.jux(f)</dt><dd>do f on the right side only (stereo, wide)</dd>
  <dt>.off(offset, f)</dt><dd>add a copy, later by part of a cycle, with f done to it (echo, canon, harmony)</dd>
  <dt>.superimpose(f)</dt><dd>add a copy on top, with f done to it (layer, double, harmony)</dd>
</dl>
<p><code>cat(3, s("bd hh sd hh"), s("bd sd*2 sd*4"))</code></p>
<p class="cheat-note"><code>cat</code> does with whole patterns what <code>&lt;…&gt;</code> does with steps: three bars of the beat, one of the fill, and again. Each part keeps its own controls and effects, and counts only the cycles that it plays. So nothing in a part is skipped: in <code>cat(3, note("&lt;C4 D4&gt;"), note("G4"))</code> the first part plays C4 D4 C4, and D4 C4 D4 when its turn comes again. A <code>.fadeIn(8)</code> in a part takes eight cycles of that part.</p>
<p class="cheat-note">A part can be a <code>cat</code> itself: <code>cat(16, verse, 8, chorus)</code>, where <code>verse</code> is <code>cat(3, beat, fill)</code>. A pattern that is longer than its turn is cut there and goes on in the next one; give it the number of its cycles to hear all of it at once.</p>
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
<!-- vocabulary: song section part part_id fill bpm song.repeat -->
<dl>
  <dt>song(item, …)</dt><dd>a piece that ends: its sections, then the parts that play them in order (arrangement)</dd>
  <dt>section("name", length, pattern)</dt><dd>name a pattern and say how many cycles it lasts (intro, verse, chorus, drop)</dd>
  <dt>part("name", "section", start?)</dt><dd>play a section after the parts before it, or from a start in cycles</dd>
  <dt>part_id("id", "name", "section", start?)</dt><dd>a part with an id that stays when its name changes</dd>
  <dt>fill("prefix", "section")</dt><dd>play a section wherever no part plays (gaps, breaks)</dd>
  <dt>bpm(tempo)</dt><dd>tempo of the song in beats per minute</dd>
  <dt>.repeat()</dt><dd>start the song again when it ends (loop)</dd>
</dl>
<!-- vocabulary: bpm; delay; master; -->
<dl>
  <dt>bpm(tempo);</dt><dd>tempo in beats per minute, 4 beats per cycle; 120 without it</dd>
  <dt>delay(left_beats, right_beats?, feedback?, damping?);</dt><dd>times of the shared echo in beats, left and right, and how much repeats and is damped (0 to 0.95); without it, 0.75, 1, 0.42 and 0.35; right is as left when only left is given</dd>
  <dt>master(drive, compression?);</dt><dd>the whole mix: saturation (distortion) and glue compressor, from 0 to 1; off without it</dd>
</dl>
<p class="cheat-note">Without a start, a part begins at the latest end of the parts before it. <code>bpm</code> can be changed while the song plays. Parts that overlap play together. Each part needs an id of its own: the name in <code>part</code>, or the first argument of <code>part_id</code>, which stays when the name on display changes.</p>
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

The main-thread `authoring.project_notation` export adds compiled
`events` with source-node indices, start/end cycle positions, and pitches.
Exact event origins link repeated events and chord voices back to the same
written atom. Rests remain selectable source nodes without fabricated events.
The projection covers the quoted notation, not outer expression transforms,
arrangements, or the accepted playback state.

Projection has independent source/depth/node and query-work bounds, with at
most 2,048 emitted events over a window of at most 64 cycles. Explicit chord
voices count individually toward the same event bound, which counts the events
the projection query returns. Before querying, it checks the query cost the
notation's pattern document carries for its zero-aligned, whole-cycle window
against a limit of its own for that work, and the player's for nesting and exact
time; it does not weaken
runtime admission for arbitrary playback queries. Projection errors disable
unsafe graphical edits without preventing ordinary text editing.

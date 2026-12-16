import assert from 'node:assert/strict';
import { host } from './host.mjs';
import * as compiler from '../../_build/js/release/build/browser_authoring/browser_authoring.js';

export function transitions(h, check) {
  assert(h.init_sample_store(48000) && h.init_scheduler_graph(128));
  h.player_onset_enable(1);
  const scores = host(h);
  function submit(text, restart, expected = 'accepted') {
    let draft;
    compiler.create_draft(text, compiler.factory_catalog(), d => { draft = d; }, assert.fail);
    const wire = JSON.parse(compiler.prepare_playback(draft)).input;
    assert.equal(scores.publish(wire, restart, expected === 'expired' ? 0 : 1), null);
    const before = [h.base(), h.scheduler_sample_position(), h.scheduler_bpm()];
    assert.equal(check(`${expected} restart=${restart}`, scores.decide), expected);
    if (expected !== 'accepted') assert.deepEqual([h.base(), h.scheduler_sample_position(), h.scheduler_bpm()], before);
  }
  const loop = 'bpm(300);silence()';
  submit(loop, false);
  assert.equal(h.player_state(), 1);
  assert.equal(check('play', h.player_play), 0);
  assert.equal(check('pause', h.player_pause), 0);
  submit('note("60").pan(ramp)', false);
  assert.equal(h.player_state(), 3);
  assert.equal(check('resume', h.player_play), 0);
  // At 1000 BPM, fast(90) puts exactly one cycle in each 128-frame block.
  // The edit changes the ratchet count without resetting the rotation.
  const rotated = n => `bpm(1000);note("60 64").pan(saw).iter(2).ply(${n}).fast(90)`;
  h.player_onset_clear();
  submit(rotated(2), true);
  assert(h.process_scheduler_block());
  submit(rotated(1), false);
  assert(h.process_scheduler_block());
  assert.deepEqual(Array.from({ length: h.player_onset_count() }, (_, i) =>
    [h.player_onset_field(i, 0), h.player_onset_field(i, 5)]),
    [[0, 60], [32, 60], [64, 64], [96, 64], [128, 64], [192, 60]]);
  const song = offset => `song(bpm(120),section("a",1/192000,note("60").pan(ramp)),part("p","a",${offset}/192000))`;
  submit(song(255), false, 'restart-required');
  submit(song(255), true, 'expired');
  // A half sample is 1/192000 cycle at the original tempo. The second
  // part starts exactly at sample 128, in the replacement's first query.
  h.player_signal_enable(1);
  for (const offset of [254, 255, 256]) {
    for (const paused of [false, true]) {
      for (const tempo of [60, 120, 180]) {
        const pair = (bpm, pitch) => `song(bpm(${bpm}),
          section("a",1/192000,note("${pitch}").pan(tri).release(2)),
          section("b",1,note("${pitch + 12}").pan(saw).release(2)),
          part("p","a",${offset}/192000),part("q","b",256/192000))`;
        h.player_onset_clear();
        submit(pair(120, 60), true);
        assert(h.process_scheduler_block());
        assert.equal(h.player_onset_count(), offset === 254 ? 1 : 0);
        if (paused) assert.equal(check('pause with pending boundary', h.player_pause), 0);
        submit(pair(tempo, 61), false);
        if (paused) {
          assert(check('paused block', h.process_scheduler_block));
          assert.equal(h.scheduler_sample_position(), 128);
          assert.equal(check('resume at boundary', h.player_play), 0);
        }
        assert(h.process_scheduler_block());
        const hits = Array.from({ length: h.player_onset_count() }, (_, i) =>
          [h.player_onset_field(i, 0), h.player_onset_field(i, 5)]);
        assert.deepEqual(hits, [[offset === 254 ? 127 : 128, offset === 256 ? 61 : 60], [128, 73]],
          JSON.stringify({ offset, paused, tempo }));
        h.player_signal_clear();
        assert(h.process_scheduler_block());
        assert.equal(h.player_signal_count(), 2, 'both generations still follow their signals');
        assert.equal(h.player_onset_count(), 2, 'carry consumed once');
      }
    }
  }
  // The fourth edit lands at 384 with three old releases, a carried note
  // at 383.5 and a fresh one at 384. All five must keep their own origins.
  const parts = [0, 256, 512, 767, 768].map((at, i) => `part("p${i}","a",${at}/192000)`);
  h.player_onset_clear();
  for (let i = 0; i < 4; i++) {
    const text = `song(bpm(${i === 3 ? 180 : 120}),
      section("a",1/192000,note("${60 + i}").pan("0 1 0").gain(saw).release(2)),${parts.join(',')})`;
    h.player_signal_clear();
    submit(text, i === 0);
    assert(h.process_scheduler_block());
  }
  assert.equal(h.scheduler_bpm(), 180);
  assert.equal(h.player_onset_count(), 5);
  assert.deepEqual(Array.from({ length: 5 }, (_, i) => [h.player_onset_field(i, 0), h.player_onset_field(i, 5)]),
    [[0, 60], [128, 61], [256, 62], [384, 62], [384, 63]]);
  const epochs = () => new Set(Array.from({ length: h.player_signal_count() }, (_, i) => h.player_signal_field(i, 1)));
  assert.equal(epochs().size, 3);
  h.player_signal_clear();
  assert(h.process_scheduler_block());
  assert.equal(epochs().size, 4);
  // The old images cost 3 visits per gain plus one release link each.
  // The candidate reserves 29 × 280 reads with no future followers.
  const layer = count => 'note("67")' + '.gain(0.9)'.repeat(count);
  const candidate = `bpm(120);delay(0.5);stack(${Array(29).fill(layer(5)).join(',')})`;
  // QuickCheck seed 570, ([], 0x27, false, false): moving a control
  // one level deeper adds two reads despite the same control count.
  const shifted = [layer(4), layer(6), ...Array(27).fill(layer(5))];
  for (const [n, text, outcome] of [
    [5, `bpm(120);stack(${shifted.join(',')})`, 'evaluation-limit'],
    [5, candidate, 'accepted'], [6, candidate, 'accepted'], [7, candidate, 'evaluation-limit'],
  ]) {
    for (let i = 0; i < n; i++) {
      const gains = Math.floor(22 / n) + Number(i < 22 % n);
      submit(`bpm(1000);note("${48 + i}")${'.gain(saw)'.repeat(gains)}.release(2).fast(90)`, i === 0);
      assert(h.process_scheduler_block());
    }
    h.player_signal_clear();
    submit(text, false, outcome);
    assert(h.process_scheduler_block());
    assert.equal(h.player_signal_count(), n);
    submit(text, true);
    assert(h.process_scheduler_block());
  }
  h.player_signal_enable(0);
  // Each member can intersect two cycles. The next wider overlay must
  // fail in the writer, leaving no decision for the audio thread.
  const overlay = n => `let a=note("60");stack(${Array(n).fill('a').join(',')})`;
  for (const n of [127, 128]) {
    h.player_onset_clear();
    submit(overlay(n), true);
    assert(h.process_scheduler_block());
    assert.equal(h.player_onset_count(), n);
  }
  const problem = scores.publish(JSON.stringify({ schema: 2, text: overlay(129) }), true);
  assert.match(problem.message, /events: 258, limit 256/);
  for (const offset of [254, 255, 256]) {
    for (const replay of [false, true]) {
      h.player_onset_clear();
      submit(song(offset), true);
      assert(h.process_scheduler_block());
      assert.equal(h.player_state(), offset === 256 ? 2 : 4);
      assert.equal(h.player_onset_count(), offset === 254 ? 1 : 0);
      if (offset === 255) {
        const endpoint = h.scheduler_sample_position();
        for (let i = 0; i < 135; i++) submit(loop, false);
        assert.equal(h.scheduler_sample_position(), endpoint);
        assert.equal(h.scheduler_bpm(), 300);
        if (replay) assert.equal(check('replay', h.player_play), 0);
      }
      assert(h.process_scheduler_block() && h.process_scheduler_block());
      const muted = offset === 255 && replay;
      assert.equal(h.player_onset_count(), muted ? 0 : 1);
      if (!muted) assert.equal(h.player_onset_field(0, 0), offset === 254 ? 127 : 128);
    }
  }
}

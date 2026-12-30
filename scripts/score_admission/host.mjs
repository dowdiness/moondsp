import { wasmFunction } from '../../web/moonbit-wasm.js';
import { pushText } from '../../web/sample-loader.js';

const nothing = wasmFunction(() => {});

// The calls of web/live/src/score-program.ts, without TypeScript. `h` is an instance of
// the browser program that has a player.
export function host(h) {
  const outcomes = ['accepted', 'rejected', 'restart-required', 'problem'];
  function answer(code) {
    let message = '';
    for (let i = 0; code && i < h.player_error_length(); i++) message += String.fromCharCode(h.player_error_char(i));
    return { outcome: outcomes[code], message };
  }
  return {
    /** Compile `text`. The numbers stay in the program, and `take` plays them. */
    compile(text) {
      pushText(h, text);
      return answer(h.score_compile());
    },
    take: restart => answer(h.score_take(restart ? 1 : 0, nothing)),
    again: () => answer(h.score_restart(nothing)),
  };
}

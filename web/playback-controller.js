const OUTCOMES = ["accepted", "rejected", "restart-required"];
const PLAYBACK_STATES = ["Empty", "Ready", "Playing", "Paused", "Ended", "Fault"];
const PLAYBACK_MODES = ["none", "pattern", "song"];

function decodeAbiValue(value, values) {
  return Number.isInteger(value) && value >= 0 && value < values.length ? values[value] : undefined;
}

export class PlaybackController {
  constructor(wasm, post) {
    this.wasm = wasm;
    this.post = post;
    // MessagePort copies synchronously. Keep the accepted wire free of a
    // diagnostic even when the previous decision was a refusal.
    const fields = { run: 0, state: "Empty", mode: "none", cyclePosition: 0, samplePosition: 0, tempo: 0, rejectedCount: 0 };
    this.status = { type: "player-status", ...fields };
    this.accepted = { type: "player-receipt", id: 0, outcome: "accepted", ...fields };
    this.refused = { ...this.accepted, outcome: "rejected", message: "" };
  }

  errorMessage() {
    const codes = [];
    for (let i = 0; i < this.wasm.get_playback_error_length(); i++) {
      codes.push(this.wasm.get_playback_error_char(i));
    }
    return codes.map(code => String.fromCharCode(code)).join("") || "playback request failed";
  }

  snapshot(target) {
    target.state = decodeAbiValue(this.wasm.player_state(), PLAYBACK_STATES);
    target.mode = decodeAbiValue(this.wasm.player_mode(), PLAYBACK_MODES);
    target.cyclePosition = this.wasm.scheduler_cycle_position();
    target.samplePosition = this.wasm.scheduler_sample_position();
    target.tempo = this.wasm.scheduler_bpm();
    target.rejectedCount = this.wasm.player_rejected_count();
    return target;
  }

  reportStatus(run) {
    this.status.run = run;
    this.post(this.snapshot(this.status));
  }

  // Refusals carry a diagnostic; an unknown status leaves `outcome` undefined,
  // which the page rejects as a protocol error.
  receipt(id, run, status, message) {
    const outcome = decodeAbiValue(status, OUTCOMES);
    const reply = outcome === "accepted" ? this.accepted : this.refused;
    reply.id = id;
    reply.run = run;
    reply.outcome = outcome;
    if (reply === this.refused) reply.message = message ?? this.errorMessage();
    this.post(this.snapshot(reply));
  }


  decision(id, code, run) {
    switch (code) {
      case 1: return this.receipt(id, run, 0);
      case 2: return this.receipt(id, run, 2, "song layout changed; restart required");
      case 3: return;
      case 4: return this.receipt(id, run, 1, "repeat shorter than one audio block");
      case 5: return this.receipt(id, run, 1, "song end out of range");
      case 6: return this.receipt(id, run, 1, "evaluation limit exceeded");
      default: throw Error("Broken playback session");
    }
  }

  handle(data) {
    if (!data || typeof data !== "object") return;
    if ((data.type === "player-play" || data.type === "player-pause") &&
        (!Number.isInteger(data.id) || data.id <= 0 || data.id > 0x7fffffff)) {
      this.post({ type: "error", message: "invalid Player request id" });
      return;
    }
    switch (data.type) {
      case "player-play": {
        const status = this.wasm.player_play();
        this.receipt(data.id, data.run, status);
        break;
      }
      case "player-pause": {
        const status = this.wasm.player_pause();
        this.receipt(data.id, data.run, status);
        break;
      }
    }
  }
}

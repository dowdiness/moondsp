type State<T> = { kind: "idle" } | { kind: "working"; next: T | null };

export function mailbox<T extends object>(send: (item: T) => void) {
  let state: State<T> = { kind: "idle" };
  return {
    submit(item: T) {
      if (state.kind === "idle") {
        send(item);
        state = { kind: "working", next: null };
        return null;
      }
      const previous = state.next;
      state.next = item;
      return previous;
    },
    finish() {
      if (state.kind === "idle") throw Error("Unexpected compiler reply");
      if (state.next) {
        send(state.next);
        state.next = null;
      } else {
        state = { kind: "idle" };
      }
    },
    stop() {
      if (state.kind === "working") state.next = null;
    },
  };
}

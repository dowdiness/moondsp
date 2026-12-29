/** Instantiates a compiled MoonBit wasm-gc module with its required FFI imports. */
export function instantiateMoonBitWasm(module) {
  return new WebAssembly.Instance(module, {
    spectest: { print_char() {} },
    "moonbit:ffi": {
      make_closure(funcref, closure) {
        return funcref.bind(null, closure);
      },
    },
  });
}

// (module (import "" "" (func)) (export "f" (func 0)))
const PASS = new Uint8Array([
  0, 97, 115, 109, 1, 0, 0, 0, // the header
  1, 4, 1, 96, 0, 0, // type 0: () -> ()
  2, 5, 1, 0, 0, 0, 0, // import "" "" of type 0
  7, 5, 1, 1, 102, 0, 0, // export "f"
]);

/** `run` as a function that MoonBit can be given: it takes only those of WebAssembly. */
export function wasmFunction(run) {
  return new WebAssembly.Instance(new WebAssembly.Module(PASS), { "": { "": run } }).exports.f;
}

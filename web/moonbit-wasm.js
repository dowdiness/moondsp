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

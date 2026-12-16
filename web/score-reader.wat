(module
  (import "arena" "memory" (memory 197 197 shared))
  (func (export "read") (param i32) (result i32)
    (i32.load (i32.shl (local.get 0) (i32.const 2)))))

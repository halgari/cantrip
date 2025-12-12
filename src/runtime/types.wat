;; types.wat - WasmGC type definitions for Cantrip runtime
;;
;; This module defines the core type hierarchy using wasmgc structs.
;; All Cantrip values at runtime are represented using these types.
;;
;; Type Hierarchy:
;;   $value (root)
;;   ├── $boxed-i32
;;   ├── $boxed-i64
;;   ├── $boxed-f32
;;   ├── $boxed-f64
;;   ├── $cons
;;   ├── $symbol
;;   ├── $string
;;   ├── $vector
;;   ├── $closure
;;   └── $continuation

(module
  ;; ============================================================
  ;; Root Value Type (T051)
  ;; ============================================================

  ;; All Cantrip values inherit from $value
  ;; This enables polymorphism via (ref $value)
  (type $value (sub (struct)))

  ;; ============================================================
  ;; Boxed Primitive Types (T052)
  ;; ============================================================

  ;; Boxed 32-bit integer
  (type $boxed-i32 (sub $value (struct
    (field $value i32)
  )))

  ;; Boxed 64-bit integer
  (type $boxed-i64 (sub $value (struct
    (field $value i64)
  )))

  ;; Boxed 32-bit float
  (type $boxed-f32 (sub $value (struct
    (field $value f32)
  )))

  ;; Boxed 64-bit float
  (type $boxed-f64 (sub $value (struct
    (field $value f64)
  )))

  ;; ============================================================
  ;; Composite Types (T053)
  ;; ============================================================

  ;; Byte array for string data
  (type $bytes (array (mut i8)))

  ;; String: length + UTF-8 bytes
  (type $string (sub $value (struct
    (field $len i32)
    (field $data (ref $bytes))
  )))

  ;; Symbol: interned string with unique ID for fast comparison
  (type $symbol (sub $value (struct
    (field $id i32)
    (field $name (ref $string))
  )))

  ;; Cons cell: car + cdr (linked list node)
  (type $cons (sub $value (struct
    (field $car (ref null $value))
    (field $cdr (ref null $value))
  )))

  ;; Array of values
  (type $value-array (array (mut (ref null $value))))

  ;; Vector: fixed-size array of values
  (type $vector (sub $value (struct
    (field $len i32)
    (field $data (ref $value-array))
  )))

  ;; ============================================================
  ;; Function Types
  ;; ============================================================

  ;; Generic closure environment (specialized per closure)
  (type $closure-env (sub (struct)))

  ;; Closure: code pointer + captured environment
  (type $closure (sub $value (struct
    (field $arity i32)
    (field $env (ref null $closure-env))
    ;; Function reference stored separately due to WASM typing constraints
  )))

  ;; ============================================================
  ;; Continuation Types (for Phase 5)
  ;; ============================================================

  ;; Stack frame for CPS-based continuations
  (type $frame (struct
    (field $next (ref null $frame))
    (field $return-point i32)
    (field $locals (ref $value-array))
  ))

  ;; Handler: continuation delimiter
  (type $handler (struct
    (field $prompt (ref $value))
    (field $parent (ref null $handler))
    (field $frame (ref null $frame))
  ))

  ;; Reified continuation
  (type $continuation (sub $value (struct
    (field $frames (ref null $frame))
    (field $handler (ref $handler))
    (field $invoked i32)
  )))

  ;; ============================================================
  ;; Type Tags (for type-of)
  ;; ============================================================

  ;; Type tag constants - used by type-of function
  ;; These are returned as i32 values
  (global $TYPE_TAG_I32 (export "TYPE_TAG_I32") i32 (i32.const 1))
  (global $TYPE_TAG_I64 (export "TYPE_TAG_I64") i32 (i32.const 2))
  (global $TYPE_TAG_F32 (export "TYPE_TAG_F32") i32 (i32.const 3))
  (global $TYPE_TAG_F64 (export "TYPE_TAG_F64") i32 (i32.const 4))
  (global $TYPE_TAG_STRING (export "TYPE_TAG_STRING") i32 (i32.const 5))
  (global $TYPE_TAG_SYMBOL (export "TYPE_TAG_SYMBOL") i32 (i32.const 6))
  (global $TYPE_TAG_CONS (export "TYPE_TAG_CONS") i32 (i32.const 7))
  (global $TYPE_TAG_VECTOR (export "TYPE_TAG_VECTOR") i32 (i32.const 8))
  (global $TYPE_TAG_CLOSURE (export "TYPE_TAG_CLOSURE") i32 (i32.const 9))
  (global $TYPE_TAG_CONTINUATION (export "TYPE_TAG_CONTINUATION") i32 (i32.const 10))
  (global $TYPE_TAG_NIL (export "TYPE_TAG_NIL") i32 (i32.const 0))

  ;; ============================================================
  ;; Nil Singleton
  ;; ============================================================

  ;; Nil is represented as a null reference
  ;; We use (ref null $value) where null represents nil

  ;; Helper to check for nil
  (func $is-nil (export "is-nil") (param $v (ref null $value)) (result i32)
    (ref.is_null (local.get $v))
  )

  ;; ============================================================
  ;; Type Exports
  ;; ============================================================

  ;; Export types for use by other modules
  ;; (Types are exported implicitly when used in exported functions)
)

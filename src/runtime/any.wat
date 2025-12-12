;; any.wat - Boxing/unboxing runtime for Cantrip's 'any' type
;;
;; This module implements dynamic typing using linear memory,
;; compatible with current tooling (wabt.js).
;;
;; Memory layout for boxed values:
;;   [tag:i32][value:varies]
;;
;; Tag values indicate the type, and the value follows immediately.
;; All allocations are aligned to 8 bytes.

(module
  ;; ============================================================
  ;; Memory and Heap Management
  ;; ============================================================

  (memory (export "memory") 2)

  ;; Heap starts at 0x1000 (4KB offset to leave room for other data)
  (global $heap_start i32 (i32.const 0x1000))
  (global $heap_ptr (mut i32) (i32.const 0x1000))

  ;; Allocate bytes from heap (8-byte aligned)
  (func $alloc (param $size i32) (result i32)
    (local $ptr i32)
    (local $aligned_size i32)
    ;; Align size to 8 bytes
    (local.set $aligned_size
      (i32.and
        (i32.add (local.get $size) (i32.const 7))
        (i32.const -8)
      )
    )
    (local.set $ptr (global.get $heap_ptr))
    (global.set $heap_ptr
      (i32.add (global.get $heap_ptr) (local.get $aligned_size))
    )
    (local.get $ptr)
  )

  ;; Reset heap (for testing)
  (func $heap_reset (export "heap_reset")
    (global.set $heap_ptr (global.get $heap_start))
  )

  ;; ============================================================
  ;; Type Tag Constants
  ;; ============================================================

  (global $TYPE_NIL (export "TYPE_NIL") i32 (i32.const 0))
  (global $TYPE_I32 (export "TYPE_I32") i32 (i32.const 1))
  (global $TYPE_I64 (export "TYPE_I64") i32 (i32.const 2))
  (global $TYPE_F32 (export "TYPE_F32") i32 (i32.const 3))
  (global $TYPE_F64 (export "TYPE_F64") i32 (i32.const 4))
  (global $TYPE_STRING (export "TYPE_STRING") i32 (i32.const 5))
  (global $TYPE_SYMBOL (export "TYPE_SYMBOL") i32 (i32.const 6))
  (global $TYPE_CONS (export "TYPE_CONS") i32 (i32.const 7))
  (global $TYPE_VECTOR (export "TYPE_VECTOR") i32 (i32.const 8))
  (global $TYPE_CLOSURE (export "TYPE_CLOSURE") i32 (i32.const 9))

  ;; ============================================================
  ;; NIL Singleton
  ;; ============================================================

  ;; NIL is represented by address 0 (null pointer)
  (func $nil (export "nil") (result i32)
    (i32.const 0)
  )

  (func $is_nil (export "is_nil") (param $v i32) (result i32)
    (i32.eqz (local.get $v))
  )

  ;; ============================================================
  ;; Type Introspection
  ;; ============================================================

  ;; Get type tag from a boxed value
  ;; Returns TYPE_NIL for null pointer
  (func $type_of (export "type_of") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (global.get $TYPE_NIL))
      (else (i32.load (local.get $v)))
    )
  )

  ;; ============================================================
  ;; Boxing Functions
  ;; ============================================================

  ;; Box an i32 value
  ;; Layout: [tag:i32][value:i32] = 8 bytes
  (func $box_i32 (export "box_i32") (param $v i32) (result i32)
    (local $ptr i32)
    (local.set $ptr (call $alloc (i32.const 8)))
    (i32.store (local.get $ptr) (global.get $TYPE_I32))
    (i32.store (i32.add (local.get $ptr) (i32.const 4)) (local.get $v))
    (local.get $ptr)
  )

  ;; Box an i64 value
  ;; Layout: [tag:i32][pad:i32][value:i64] = 16 bytes
  (func $box_i64 (export "box_i64") (param $v i64) (result i32)
    (local $ptr i32)
    (local.set $ptr (call $alloc (i32.const 16)))
    (i32.store (local.get $ptr) (global.get $TYPE_I64))
    (i64.store (i32.add (local.get $ptr) (i32.const 8)) (local.get $v))
    (local.get $ptr)
  )

  ;; Box an f32 value
  ;; Layout: [tag:i32][value:f32] = 8 bytes
  (func $box_f32 (export "box_f32") (param $v f32) (result i32)
    (local $ptr i32)
    (local.set $ptr (call $alloc (i32.const 8)))
    (i32.store (local.get $ptr) (global.get $TYPE_F32))
    (f32.store (i32.add (local.get $ptr) (i32.const 4)) (local.get $v))
    (local.get $ptr)
  )

  ;; Box an f64 value
  ;; Layout: [tag:i32][pad:i32][value:f64] = 16 bytes
  (func $box_f64 (export "box_f64") (param $v f64) (result i32)
    (local $ptr i32)
    (local.set $ptr (call $alloc (i32.const 16)))
    (i32.store (local.get $ptr) (global.get $TYPE_F64))
    (f64.store (i32.add (local.get $ptr) (i32.const 8)) (local.get $v))
    (local.get $ptr)
  )

  ;; ============================================================
  ;; Unboxing Functions
  ;; ============================================================

  ;; Unbox i32 - traps if wrong type
  (func $unbox_i32 (export "unbox_i32") (param $v i32) (result i32)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_I32))
      (then (unreachable))
    )
    (i32.load (i32.add (local.get $v) (i32.const 4)))
  )

  ;; Unbox i64 - traps if wrong type
  (func $unbox_i64 (export "unbox_i64") (param $v i32) (result i64)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_I64))
      (then (unreachable))
    )
    (i64.load (i32.add (local.get $v) (i32.const 8)))
  )

  ;; Unbox f32 - traps if wrong type
  (func $unbox_f32 (export "unbox_f32") (param $v i32) (result f32)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_F32))
      (then (unreachable))
    )
    (f32.load (i32.add (local.get $v) (i32.const 4)))
  )

  ;; Unbox f64 - traps if wrong type
  (func $unbox_f64 (export "unbox_f64") (param $v i32) (result f64)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_F64))
      (then (unreachable))
    )
    (f64.load (i32.add (local.get $v) (i32.const 8)))
  )

  ;; ============================================================
  ;; Type Predicates
  ;; ============================================================

  (func $is_i32 (export "is_i32") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (i32.const 0))
      (else (i32.eq (i32.load (local.get $v)) (global.get $TYPE_I32)))
    )
  )

  (func $is_i64 (export "is_i64") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (i32.const 0))
      (else (i32.eq (i32.load (local.get $v)) (global.get $TYPE_I64)))
    )
  )

  (func $is_f32 (export "is_f32") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (i32.const 0))
      (else (i32.eq (i32.load (local.get $v)) (global.get $TYPE_F32)))
    )
  )

  (func $is_f64 (export "is_f64") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (i32.const 0))
      (else (i32.eq (i32.load (local.get $v)) (global.get $TYPE_F64)))
    )
  )

  (func $is_cons (export "is_cons") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (i32.const 0))
      (else (i32.eq (i32.load (local.get $v)) (global.get $TYPE_CONS)))
    )
  )

  (func $is_vector (export "is_vector") (param $v i32) (result i32)
    (if (result i32) (i32.eqz (local.get $v))
      (then (i32.const 0))
      (else (i32.eq (i32.load (local.get $v)) (global.get $TYPE_VECTOR)))
    )
  )

  ;; ============================================================
  ;; Polymorphic Arithmetic
  ;; ============================================================

  ;; Add two boxed values - dispatches based on type
  (func $any_add (export "any_add") (param $a i32) (param $b i32) (result i32)
    (local $tag_a i32)
    (local.set $tag_a (i32.load (local.get $a)))

    ;; i32 + i32
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I32))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_I32))
          (then
            (return
              (call $box_i32
                (i32.add
                  (i32.load (i32.add (local.get $a) (i32.const 4)))
                  (i32.load (i32.add (local.get $b) (i32.const 4)))
                )
              )
            )
          )
        )
      )
    )

    ;; i64 + i64
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I64))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_I64))
          (then
            (return
              (call $box_i64
                (i64.add
                  (i64.load (i32.add (local.get $a) (i32.const 8)))
                  (i64.load (i32.add (local.get $b) (i32.const 8)))
                )
              )
            )
          )
        )
      )
    )

    ;; f32 + f32
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_F32))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_F32))
          (then
            (return
              (call $box_f32
                (f32.add
                  (f32.load (i32.add (local.get $a) (i32.const 4)))
                  (f32.load (i32.add (local.get $b) (i32.const 4)))
                )
              )
            )
          )
        )
      )
    )

    ;; f64 + f64
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_F64))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_F64))
          (then
            (return
              (call $box_f64
                (f64.add
                  (f64.load (i32.add (local.get $a) (i32.const 8)))
                  (f64.load (i32.add (local.get $b) (i32.const 8)))
                )
              )
            )
          )
        )
      )
    )

    ;; Type mismatch
    (unreachable)
  )

  ;; Subtract two boxed values
  (func $any_sub (export "any_sub") (param $a i32) (param $b i32) (result i32)
    (local $tag_a i32)
    (local.set $tag_a (i32.load (local.get $a)))

    ;; i32 - i32
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I32))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_I32))
          (then
            (return
              (call $box_i32
                (i32.sub
                  (i32.load (i32.add (local.get $a) (i32.const 4)))
                  (i32.load (i32.add (local.get $b) (i32.const 4)))
                )
              )
            )
          )
        )
      )
    )

    ;; f64 - f64
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_F64))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_F64))
          (then
            (return
              (call $box_f64
                (f64.sub
                  (f64.load (i32.add (local.get $a) (i32.const 8)))
                  (f64.load (i32.add (local.get $b) (i32.const 8)))
                )
              )
            )
          )
        )
      )
    )

    (unreachable)
  )

  ;; Multiply two boxed values
  (func $any_mul (export "any_mul") (param $a i32) (param $b i32) (result i32)
    (local $tag_a i32)
    (local.set $tag_a (i32.load (local.get $a)))

    ;; i32 * i32
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I32))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_I32))
          (then
            (return
              (call $box_i32
                (i32.mul
                  (i32.load (i32.add (local.get $a) (i32.const 4)))
                  (i32.load (i32.add (local.get $b) (i32.const 4)))
                )
              )
            )
          )
        )
      )
    )

    ;; f64 * f64
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_F64))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_F64))
          (then
            (return
              (call $box_f64
                (f64.mul
                  (f64.load (i32.add (local.get $a) (i32.const 8)))
                  (f64.load (i32.add (local.get $b) (i32.const 8)))
                )
              )
            )
          )
        )
      )
    )

    (unreachable)
  )

  ;; ============================================================
  ;; Cons Cell Operations
  ;; Layout: [tag:i32][car:i32][cdr:i32] = 12 bytes (aligned to 16)
  ;; ============================================================

  ;; Create a cons cell
  (func $cons (export "cons") (param $car i32) (param $cdr i32) (result i32)
    (local $ptr i32)
    (local.set $ptr (call $alloc (i32.const 16)))
    (i32.store (local.get $ptr) (global.get $TYPE_CONS))
    (i32.store (i32.add (local.get $ptr) (i32.const 4)) (local.get $car))
    (i32.store (i32.add (local.get $ptr) (i32.const 8)) (local.get $cdr))
    (local.get $ptr)
  )

  ;; Get car of cons cell
  (func $car (export "car") (param $c i32) (result i32)
    (if (i32.ne (i32.load (local.get $c)) (global.get $TYPE_CONS))
      (then (unreachable))
    )
    (i32.load (i32.add (local.get $c) (i32.const 4)))
  )

  ;; Get cdr of cons cell
  (func $cdr (export "cdr") (param $c i32) (result i32)
    (if (i32.ne (i32.load (local.get $c)) (global.get $TYPE_CONS))
      (then (unreachable))
    )
    (i32.load (i32.add (local.get $c) (i32.const 8)))
  )

  ;; ============================================================
  ;; Vector Operations
  ;; Layout: [tag:i32][len:i32][data...] = 8 + len*4 bytes
  ;; ============================================================

  ;; Create a vector (filled with nil)
  (func $make_vector (export "make_vector") (param $len i32) (result i32)
    (local $ptr i32)
    (local $data_size i32)
    (local $i i32)

    ;; Calculate size: 8 (header) + len * 4 (data)
    (local.set $data_size (i32.mul (local.get $len) (i32.const 4)))
    (local.set $ptr (call $alloc (i32.add (i32.const 8) (local.get $data_size))))

    ;; Write header
    (i32.store (local.get $ptr) (global.get $TYPE_VECTOR))
    (i32.store (i32.add (local.get $ptr) (i32.const 4)) (local.get $len))

    ;; Initialize data to nil (0)
    (local.set $i (i32.const 0))
    (block $done
      (loop $init
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store
          (i32.add
            (i32.add (local.get $ptr) (i32.const 8))
            (i32.mul (local.get $i) (i32.const 4))
          )
          (i32.const 0)
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $init)
      )
    )

    (local.get $ptr)
  )

  ;; Get vector length
  (func $vector_length (export "vector_length") (param $v i32) (result i32)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_VECTOR))
      (then (unreachable))
    )
    (i32.load (i32.add (local.get $v) (i32.const 4)))
  )

  ;; Get vector element
  (func $vector_ref (export "vector_ref") (param $v i32) (param $idx i32) (result i32)
    (local $len i32)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_VECTOR))
      (then (unreachable))
    )
    (local.set $len (i32.load (i32.add (local.get $v) (i32.const 4))))
    (if (i32.ge_u (local.get $idx) (local.get $len))
      (then (unreachable))
    )
    (i32.load
      (i32.add
        (i32.add (local.get $v) (i32.const 8))
        (i32.mul (local.get $idx) (i32.const 4))
      )
    )
  )

  ;; Set vector element
  (func $vector_set (export "vector_set") (param $v i32) (param $idx i32) (param $val i32)
    (local $len i32)
    (if (i32.ne (i32.load (local.get $v)) (global.get $TYPE_VECTOR))
      (then (unreachable))
    )
    (local.set $len (i32.load (i32.add (local.get $v) (i32.const 4))))
    (if (i32.ge_u (local.get $idx) (local.get $len))
      (then (unreachable))
    )
    (i32.store
      (i32.add
        (i32.add (local.get $v) (i32.const 8))
        (i32.mul (local.get $idx) (i32.const 4))
      )
      (local.get $val)
    )
  )

  ;; ============================================================
  ;; Comparison Functions
  ;; ============================================================

  ;; Equality for boxed values
  (func $any_eq (export "any_eq") (param $a i32) (param $b i32) (result i32)
    (local $tag_a i32)

    ;; Both nil?
    (if (i32.and (i32.eqz (local.get $a)) (i32.eqz (local.get $b)))
      (then (return (i32.const 1)))
    )

    ;; One nil, one not?
    (if (i32.or (i32.eqz (local.get $a)) (i32.eqz (local.get $b)))
      (then (return (i32.const 0)))
    )

    ;; Same type?
    (local.set $tag_a (i32.load (local.get $a)))
    (if (i32.ne (local.get $tag_a) (i32.load (local.get $b)))
      (then (return (i32.const 0)))
    )

    ;; Compare based on type
    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I32))
      (then
        (return
          (i32.eq
            (i32.load (i32.add (local.get $a) (i32.const 4)))
            (i32.load (i32.add (local.get $b) (i32.const 4)))
          )
        )
      )
    )

    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I64))
      (then
        (return
          (i64.eq
            (i64.load (i32.add (local.get $a) (i32.const 8)))
            (i64.load (i32.add (local.get $b) (i32.const 8)))
          )
        )
      )
    )

    (if (i32.eq (local.get $tag_a) (global.get $TYPE_F64))
      (then
        (return
          (f64.eq
            (f64.load (i32.add (local.get $a) (i32.const 8)))
            (f64.load (i32.add (local.get $b) (i32.const 8)))
          )
        )
      )
    )

    ;; Reference equality for other types
    (i32.eq (local.get $a) (local.get $b))
  )

  ;; Less than for boxed i32
  (func $any_lt (export "any_lt") (param $a i32) (param $b i32) (result i32)
    (local $tag_a i32)
    (local.set $tag_a (i32.load (local.get $a)))

    (if (i32.eq (local.get $tag_a) (global.get $TYPE_I32))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_I32))
          (then
            (return
              (i32.lt_s
                (i32.load (i32.add (local.get $a) (i32.const 4)))
                (i32.load (i32.add (local.get $b) (i32.const 4)))
              )
            )
          )
        )
      )
    )

    (if (i32.eq (local.get $tag_a) (global.get $TYPE_F64))
      (then
        (if (i32.eq (i32.load (local.get $b)) (global.get $TYPE_F64))
          (then
            (return
              (f64.lt
                (f64.load (i32.add (local.get $a) (i32.const 8)))
                (f64.load (i32.add (local.get $b) (i32.const 8)))
              )
            )
          )
        )
      )
    )

    (unreachable)
  )

  ;; Greater than for boxed values
  (func $any_gt (export "any_gt") (param $a i32) (param $b i32) (result i32)
    (call $any_lt (local.get $b) (local.get $a))
  )
)

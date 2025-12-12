;; symbols.wat - Symbol interning table for Cantrip bootstrap compiler
;;
;; Symbol Interning:
;;   - Each unique symbol string gets a unique integer ID
;;   - Symbols with same string share the same ID
;;   - Enables O(1) symbol comparison via integer equality
;;
;; Implementation:
;;   - Linear search hash table (simple, sufficient for bootstrap)
;;   - Pre-interned keywords for core forms

(module
  ;; Import memory and string operations
  (import "memory" "memory" (memory 16))
  (import "memory" "alloc" (func $alloc (param i32) (result i32)))
  (import "memory" "string_eq" (func $string_eq (param i32) (param i32) (result i32)))
  (import "memory" "make_string" (func $make_string (param i32) (result i32)))

  ;; ============================================================
  ;; Symbol Table Constants
  ;; ============================================================

  ;; Maximum number of symbols (can be increased if needed)
  (global $MAX_SYMBOLS i32 (i32.const 1024))

  ;; Symbol table layout:
  ;; Each entry: [i32 name_ptr] (4 bytes)
  ;; ID = index into table

  ;; ============================================================
  ;; Symbol Table State
  ;; ============================================================

  ;; Pointer to symbol table array
  (global $symbol_table (mut i32) (i32.const 0))

  ;; Number of symbols in table
  (global $symbol_count (mut i32) (i32.const 0))

  ;; ============================================================
  ;; Pre-interned Symbol IDs (exported)
  ;; ============================================================

  ;; Core forms
  (global $SYM_DEFN (mut i32) (i32.const 0))
  (global $SYM_DEFTYPE (mut i32) (i32.const 0))
  (global $SYM_LET (mut i32) (i32.const 0))
  (global $SYM_IF (mut i32) (i32.const 0))
  (global $SYM_FN (mut i32) (i32.const 0))
  (global $SYM_DO (mut i32) (i32.const 0))

  ;; Arithmetic operators
  (global $SYM_ADD (mut i32) (i32.const 0))
  (global $SYM_SUB (mut i32) (i32.const 0))
  (global $SYM_MUL (mut i32) (i32.const 0))
  (global $SYM_DIV (mut i32) (i32.const 0))
  (global $SYM_MOD (mut i32) (i32.const 0))

  ;; Comparison operators
  (global $SYM_LT (mut i32) (i32.const 0))
  (global $SYM_GT (mut i32) (i32.const 0))
  (global $SYM_LE (mut i32) (i32.const 0))
  (global $SYM_GE (mut i32) (i32.const 0))
  (global $SYM_EQ (mut i32) (i32.const 0))

  ;; Logical operators
  (global $SYM_AND (mut i32) (i32.const 0))
  (global $SYM_OR (mut i32) (i32.const 0))
  (global $SYM_NOT (mut i32) (i32.const 0))

  ;; Types
  (global $SYM_I32 (mut i32) (i32.const 0))
  (global $SYM_I64 (mut i32) (i32.const 0))
  (global $SYM_F32 (mut i32) (i32.const 0))
  (global $SYM_F64 (mut i32) (i32.const 0))

  ;; Export symbol IDs
  (export "SYM_DEFN" (global $SYM_DEFN))
  (export "SYM_DEFTYPE" (global $SYM_DEFTYPE))
  (export "SYM_LET" (global $SYM_LET))
  (export "SYM_IF" (global $SYM_IF))
  (export "SYM_FN" (global $SYM_FN))
  (export "SYM_DO" (global $SYM_DO))
  (export "SYM_ADD" (global $SYM_ADD))
  (export "SYM_SUB" (global $SYM_SUB))
  (export "SYM_MUL" (global $SYM_MUL))
  (export "SYM_DIV" (global $SYM_DIV))
  (export "SYM_MOD" (global $SYM_MOD))
  (export "SYM_LT" (global $SYM_LT))
  (export "SYM_GT" (global $SYM_GT))
  (export "SYM_LE" (global $SYM_LE))
  (export "SYM_GE" (global $SYM_GE))
  (export "SYM_EQ" (global $SYM_EQ))
  (export "SYM_AND" (global $SYM_AND))
  (export "SYM_OR" (global $SYM_OR))
  (export "SYM_NOT" (global $SYM_NOT))
  (export "SYM_I32" (global $SYM_I32))
  (export "SYM_I64" (global $SYM_I64))
  (export "SYM_F32" (global $SYM_F32))
  (export "SYM_F64" (global $SYM_F64))

  ;; ============================================================
  ;; Symbol Table Initialization
  ;; ============================================================

  ;; Create a string from bytes (helper for initialization)
  (func $make_keyword (param $b0 i32) (param $b1 i32) (param $b2 i32) (param $b3 i32)
                      (param $b4 i32) (param $b5 i32) (param $b6 i32) (param $len i32)
                      (result i32)
    (local $str i32)
    (local.set $str (call $make_string (local.get $len)))

    ;; Store bytes (up to 7 chars supported)
    (if (i32.gt_u (local.get $len) (i32.const 0))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 4)) (local.get $b0))))
    (if (i32.gt_u (local.get $len) (i32.const 1))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 5)) (local.get $b1))))
    (if (i32.gt_u (local.get $len) (i32.const 2))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 6)) (local.get $b2))))
    (if (i32.gt_u (local.get $len) (i32.const 3))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 7)) (local.get $b3))))
    (if (i32.gt_u (local.get $len) (i32.const 4))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 8)) (local.get $b4))))
    (if (i32.gt_u (local.get $len) (i32.const 5))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 9)) (local.get $b5))))
    (if (i32.gt_u (local.get $len) (i32.const 6))
      (then (i32.store8 (i32.add (local.get $str) (i32.const 10)) (local.get $b6))))

    (local.get $str)
  )

  ;; Initialize symbol table (T024)
  (func $symbols_init (export "symbols_init")
    ;; Allocate symbol table
    (global.set $symbol_table
      (call $alloc (i32.mul (global.get $MAX_SYMBOLS) (i32.const 4))))
    (global.set $symbol_count (i32.const 0))

    ;; Pre-intern keywords
    ;; defn (4 chars: d=100, e=101, f=102, n=110)
    (global.set $SYM_DEFN
      (call $intern_symbol
        (call $make_keyword
          (i32.const 100) (i32.const 101) (i32.const 102) (i32.const 110)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 4))))

    ;; deftype (7 chars)
    (global.set $SYM_DEFTYPE
      (call $intern_symbol
        (call $make_keyword
          (i32.const 100) (i32.const 101) (i32.const 102) (i32.const 116)
          (i32.const 121) (i32.const 112) (i32.const 101) (i32.const 7))))

    ;; let (3 chars: l=108, e=101, t=116)
    (global.set $SYM_LET
      (call $intern_symbol
        (call $make_keyword
          (i32.const 108) (i32.const 101) (i32.const 116) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; if (2 chars: i=105, f=102)
    (global.set $SYM_IF
      (call $intern_symbol
        (call $make_keyword
          (i32.const 105) (i32.const 102) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; fn (2 chars: f=102, n=110)
    (global.set $SYM_FN
      (call $intern_symbol
        (call $make_keyword
          (i32.const 102) (i32.const 110) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; do (2 chars: d=100, o=111)
    (global.set $SYM_DO
      (call $intern_symbol
        (call $make_keyword
          (i32.const 100) (i32.const 111) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; + (1 char: +=43)
    (global.set $SYM_ADD
      (call $intern_symbol
        (call $make_keyword
          (i32.const 43) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; - (1 char: -=45)
    (global.set $SYM_SUB
      (call $intern_symbol
        (call $make_keyword
          (i32.const 45) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; * (1 char: *=42)
    (global.set $SYM_MUL
      (call $intern_symbol
        (call $make_keyword
          (i32.const 42) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; / (1 char: /=47)
    (global.set $SYM_DIV
      (call $intern_symbol
        (call $make_keyword
          (i32.const 47) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; mod (3 chars: m=109, o=111, d=100)
    (global.set $SYM_MOD
      (call $intern_symbol
        (call $make_keyword
          (i32.const 109) (i32.const 111) (i32.const 100) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; < (1 char: <=60)
    (global.set $SYM_LT
      (call $intern_symbol
        (call $make_keyword
          (i32.const 60) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; > (1 char: >=62)
    (global.set $SYM_GT
      (call $intern_symbol
        (call $make_keyword
          (i32.const 62) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; <= (2 chars)
    (global.set $SYM_LE
      (call $intern_symbol
        (call $make_keyword
          (i32.const 60) (i32.const 61) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; >= (2 chars)
    (global.set $SYM_GE
      (call $intern_symbol
        (call $make_keyword
          (i32.const 62) (i32.const 61) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; = (1 char: ==61)
    (global.set $SYM_EQ
      (call $intern_symbol
        (call $make_keyword
          (i32.const 61) (i32.const 0) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; and (3 chars: a=97, n=110, d=100)
    (global.set $SYM_AND
      (call $intern_symbol
        (call $make_keyword
          (i32.const 97) (i32.const 110) (i32.const 100) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; or (2 chars: o=111, r=114)
    (global.set $SYM_OR
      (call $intern_symbol
        (call $make_keyword
          (i32.const 111) (i32.const 114) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; not (3 chars: n=110, o=111, t=116)
    (global.set $SYM_NOT
      (call $intern_symbol
        (call $make_keyword
          (i32.const 110) (i32.const 111) (i32.const 116) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; i32 (3 chars: i=105, 3=51, 2=50)
    (global.set $SYM_I32
      (call $intern_symbol
        (call $make_keyword
          (i32.const 105) (i32.const 51) (i32.const 50) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; i64 (3 chars)
    (global.set $SYM_I64
      (call $intern_symbol
        (call $make_keyword
          (i32.const 105) (i32.const 54) (i32.const 52) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; f32 (3 chars: f=102)
    (global.set $SYM_F32
      (call $intern_symbol
        (call $make_keyword
          (i32.const 102) (i32.const 51) (i32.const 50) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))

    ;; f64 (3 chars)
    (global.set $SYM_F64
      (call $intern_symbol
        (call $make_keyword
          (i32.const 102) (i32.const 54) (i32.const 52) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))
  )

  ;; ============================================================
  ;; Symbol Interning (T022, T023)
  ;; ============================================================

  ;; Intern a symbol: look up or add to table
  ;; Returns symbol ID
  (func $intern_symbol (export "intern_symbol") (param $name_ptr i32) (result i32)
    (local $i i32)
    (local $entry_ptr i32)
    (local $existing_name i32)

    ;; Search existing symbols
    (local.set $i (i32.const 0))
    (block $found
      (loop $search
        (br_if $found (i32.ge_u (local.get $i) (global.get $symbol_count)))

        ;; Get entry
        (local.set $entry_ptr
          (i32.add
            (global.get $symbol_table)
            (i32.mul (local.get $i) (i32.const 4))))
        (local.set $existing_name (i32.load (local.get $entry_ptr)))

        ;; Compare strings
        (if (call $string_eq (local.get $name_ptr) (local.get $existing_name))
          (then (return (local.get $i)))
        )

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $search)
      )
    )

    ;; Not found - add new symbol
    (local.set $i (global.get $symbol_count))

    ;; Check overflow
    (if (i32.ge_u (local.get $i) (global.get $MAX_SYMBOLS))
      (then
        ;; Symbol table full - return error ID (-1)
        (return (i32.const -1)))
    )

    ;; Store name pointer
    (local.set $entry_ptr
      (i32.add
        (global.get $symbol_table)
        (i32.mul (local.get $i) (i32.const 4))))
    (i32.store (local.get $entry_ptr) (local.get $name_ptr))

    ;; Increment count
    (global.set $symbol_count (i32.add (global.get $symbol_count) (i32.const 1)))

    ;; Return ID
    (local.get $i)
  )

  ;; ============================================================
  ;; Symbol Lookup
  ;; ============================================================

  ;; Get symbol name from ID
  (func $symbol_name (export "symbol_name") (param $id i32) (result i32)
    ;; Check bounds
    (if (i32.ge_u (local.get $id) (global.get $symbol_count))
      (then (return (i32.const 0)))
    )

    ;; Return name pointer
    (i32.load
      (i32.add
        (global.get $symbol_table)
        (i32.mul (local.get $id) (i32.const 4))))
  )

  ;; Get number of interned symbols
  (func $symbol_count (export "symbol_count") (result i32)
    (global.get $symbol_count)
  )
)

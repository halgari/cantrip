;; types.wat - Type system for Cantrip bootstrap compiler
;;
;; Type Representation:
;;   Types are represented as i32 IDs for simplicity in bootstrap
;;   - Primitive types: TYPE_I32, TYPE_I64, TYPE_F32, TYPE_F64
;;   - Reference types: built on top of primitives
;;
;; Type Environment:
;;   Stack of scopes, each scope maps variable names to types
;;   Used for type inference and checking

(module
  ;; Import memory and utilities
  (import "memory" "memory" (memory 16))
  (import "memory" "alloc" (func $alloc (param i32) (result i32)))
  (import "memory" "string_eq" (func $string_eq (param i32) (param i32) (result i32)))
  (import "memory" "string_len" (func $string_len (param i32) (result i32)))
  (import "memory" "string_data" (func $string_data (param i32) (result i32)))

  ;; Import parser for AST access
  (import "parser" "node_type" (func $node_type (param i32) (result i32)))
  (import "parser" "car" (func $car (param i32) (result i32)))
  (import "parser" "cdr" (func $cdr (param i32) (result i32)))
  (import "parser" "symbol_name" (func $get_symbol_name (param i32) (result i32)))
  (import "parser" "number_value" (func $number_value (param i32) (result i32)))
  (import "parser" "vector_len" (func $vector_len (param i32) (result i32)))
  (import "parser" "vector_data" (func $vector_data (param i32) (result i32)))
  (import "parser" "nil" (func $nil (result i32)))

  ;; Import symbol table
  (import "symbols" "intern_symbol" (func $intern_symbol (param i32) (result i32)))
  (import "symbols" "symbol_name" (func $symbol_name_from_id (param i32) (result i32)))
  (import "symbols" "SYM_I32" (global $SYM_I32 i32))
  (import "symbols" "SYM_I64" (global $SYM_I64 i32))
  (import "symbols" "SYM_F32" (global $SYM_F32 i32))
  (import "symbols" "SYM_F64" (global $SYM_F64 i32))

  ;; AST node type constants
  (global $AST_NIL i32 (i32.const 0))
  (global $AST_CONS i32 (i32.const 1))
  (global $AST_SYMBOL i32 (i32.const 2))
  (global $AST_NUMBER i32 (i32.const 3))
  (global $AST_STRING i32 (i32.const 4))
  (global $AST_VECTOR i32 (i32.const 5))

  ;; ============================================================
  ;; Type Constants (T026)
  ;; ============================================================

  ;; Primitive type IDs
  (global $TYPE_VOID i32 (i32.const 0))
  (global $TYPE_I32 i32 (i32.const 1))
  (global $TYPE_I64 i32 (i32.const 2))
  (global $TYPE_F32 i32 (i32.const 3))
  (global $TYPE_F64 i32 (i32.const 4))
  (global $TYPE_BOOL i32 (i32.const 5))  ;; Represented as i32 at runtime
  (global $TYPE_ERROR i32 (i32.const -1))

  ;; Export type constants
  (export "TYPE_VOID" (global $TYPE_VOID))
  (export "TYPE_I32" (global $TYPE_I32))
  (export "TYPE_I64" (global $TYPE_I64))
  (export "TYPE_F32" (global $TYPE_F32))
  (export "TYPE_F64" (global $TYPE_F64))
  (export "TYPE_BOOL" (global $TYPE_BOOL))
  (export "TYPE_ERROR" (global $TYPE_ERROR))

  ;; ============================================================
  ;; Type Representation (T025)
  ;; ============================================================

  ;; For bootstrap, types are just i32 IDs
  ;; Full type representation (kind, name, fields) deferred to self-hosted compiler

  ;; ============================================================
  ;; Type Environment (T028)
  ;; ============================================================

  ;; Environment entry: [i32 name_ptr][i32 type][i32 next]
  ;; Linked list of bindings

  ;; Global type environment stack
  (global $type_env (mut i32) (i32.const 0))

  ;; Create new empty scope
  (func $push_scope (export "push_scope")
    ;; For bootstrap, just use the same flat environment
    ;; Proper scoping deferred to self-hosted compiler
  )

  ;; Pop scope
  (func $pop_scope (export "pop_scope")
    ;; For bootstrap, no-op
    ;; TODO: implement proper scope management
  )

  ;; Add binding to environment
  (func $bind_type (export "bind_type") (param $name_ptr i32) (param $type i32)
    (local $entry i32)

    ;; Allocate entry: [name_ptr, type, next]
    (local.set $entry (call $alloc (i32.const 12)))

    ;; Store fields
    (i32.store (local.get $entry) (local.get $name_ptr))
    (i32.store (i32.add (local.get $entry) (i32.const 4)) (local.get $type))
    (i32.store (i32.add (local.get $entry) (i32.const 8)) (global.get $type_env))

    ;; Link to front of list
    (global.set $type_env (local.get $entry))
  )

  ;; Lookup type of variable (T029)
  (func $lookup_type (export "lookup_type") (param $name_ptr i32) (result i32)
    (local $entry i32)
    (local $entry_name i32)

    (local.set $entry (global.get $type_env))

    ;; Walk the list
    (block $not_found
      (loop $search
        ;; Check for end of list
        (br_if $not_found (i32.eqz (local.get $entry)))

        ;; Get entry name
        (local.set $entry_name (i32.load (local.get $entry)))

        ;; Compare names
        (if (call $string_eq (local.get $name_ptr) (local.get $entry_name))
          (then
            ;; Found - return type
            (return (i32.load (i32.add (local.get $entry) (i32.const 4)))))
        )

        ;; Move to next entry
        (local.set $entry (i32.load (i32.add (local.get $entry) (i32.const 8))))
        (br $search)
      )
    )

    ;; Not found - return error type
    (global.get $TYPE_ERROR)
  )

  ;; Clear environment
  (func $clear_env (export "clear_env")
    (global.set $type_env (i32.const 0))
  )

  ;; ============================================================
  ;; Parse Type Annotation (T027)
  ;; ============================================================

  ;; Parse a type from a symbol node
  ;; Returns type ID or TYPE_ERROR
  (func $parse_type (export "parse_type") (param $node i32) (result i32)
    (local $name_ptr i32)
    (local $sym_id i32)

    ;; Must be a symbol
    (if (i32.ne (call $node_type (local.get $node)) (global.get $AST_SYMBOL))
      (then (return (global.get $TYPE_ERROR)))
    )

    ;; Get symbol name
    (local.set $name_ptr (call $get_symbol_name (local.get $node)))

    ;; Intern to get symbol ID
    (local.set $sym_id (call $intern_symbol (local.get $name_ptr)))

    ;; Check against known type symbols
    (if (i32.eq (local.get $sym_id) (global.get $SYM_I32))
      (then (return (global.get $TYPE_I32)))
    )
    (if (i32.eq (local.get $sym_id) (global.get $SYM_I64))
      (then (return (global.get $TYPE_I64)))
    )
    (if (i32.eq (local.get $sym_id) (global.get $SYM_F32))
      (then (return (global.get $TYPE_F32)))
    )
    (if (i32.eq (local.get $sym_id) (global.get $SYM_F64))
      (then (return (global.get $TYPE_F64)))
    )

    ;; Unknown type
    (global.get $TYPE_ERROR)
  )

  ;; Parse type annotation from [param type] vector element pair
  ;; vector_data[i] = param name, vector_data[i+1] = type
  ;; Returns type ID
  (func $parse_type_annotation (export "parse_type_annotation")
                               (param $type_node i32) (result i32)
    (call $parse_type (local.get $type_node))
  )

  ;; ============================================================
  ;; Type Checking (T030)
  ;; ============================================================

  ;; Check if two types match
  (func $check_type_match (export "check_type_match")
                          (param $expected i32) (param $actual i32) (result i32)
    ;; For bootstrap, simple equality check
    ;; Self-hosted compiler will handle subtyping, coercion, etc.
    (i32.eq (local.get $expected) (local.get $actual))
  )

  ;; Check if type is numeric (for arithmetic operations)
  (func $is_numeric_type (export "is_numeric_type") (param $type i32) (result i32)
    (i32.or
      (i32.or
        (i32.eq (local.get $type) (global.get $TYPE_I32))
        (i32.eq (local.get $type) (global.get $TYPE_I64)))
      (i32.or
        (i32.eq (local.get $type) (global.get $TYPE_F32))
        (i32.eq (local.get $type) (global.get $TYPE_F64))))
  )

  ;; Check if type is integer (for comparison, bitwise ops)
  (func $is_integer_type (export "is_integer_type") (param $type i32) (result i32)
    (i32.or
      (i32.eq (local.get $type) (global.get $TYPE_I32))
      (i32.eq (local.get $type) (global.get $TYPE_I64)))
  )

  ;; Check if type is float
  (func $is_float_type (export "is_float_type") (param $type i32) (result i32)
    (i32.or
      (i32.eq (local.get $type) (global.get $TYPE_F32))
      (i32.eq (local.get $type) (global.get $TYPE_F64)))
  )

  ;; ============================================================
  ;; Type Names (for error messages)
  ;; ============================================================

  ;; Get type name string for display
  (func $type_name (export "type_name") (param $type i32) (result i32)
    ;; Return symbol name pointer for the type
    (if (i32.eq (local.get $type) (global.get $TYPE_VOID))
      (then (return (i32.const 0)))  ;; No name for void
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_I32))
      (then (return (call $symbol_name_from_id (global.get $SYM_I32))))
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_I64))
      (then (return (call $symbol_name_from_id (global.get $SYM_I64))))
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_F32))
      (then (return (call $symbol_name_from_id (global.get $SYM_F32))))
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_F64))
      (then (return (call $symbol_name_from_id (global.get $SYM_F64))))
    )
    ;; Unknown
    (i32.const 0)
  )

  ;; ============================================================
  ;; Type Inference Helpers
  ;; ============================================================

  ;; Infer type of a literal number
  ;; For bootstrap, all literals are i32
  (func $infer_number_type (export "infer_number_type") (param $value i32) (result i32)
    (global.get $TYPE_I32)
  )

  ;; Get result type of binary operation
  ;; Returns the common type for arithmetic ops
  (func $binop_result_type (export "binop_result_type")
                           (param $left_type i32) (param $right_type i32) (result i32)
    ;; Types must match in bootstrap compiler
    (if (i32.ne (local.get $left_type) (local.get $right_type))
      (then (return (global.get $TYPE_ERROR)))
    )

    ;; Return the common type
    (local.get $left_type)
  )

  ;; Get result type of comparison operation
  ;; Comparisons always return i32 (boolean)
  (func $comparison_result_type (export "comparison_result_type")
                                (param $left_type i32) (param $right_type i32) (result i32)
    ;; Types must match
    (if (i32.ne (local.get $left_type) (local.get $right_type))
      (then (return (global.get $TYPE_ERROR)))
    )

    ;; Comparisons return i32 (as bool)
    (global.get $TYPE_I32)
  )
)

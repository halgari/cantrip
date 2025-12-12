;; codegen.wat - WAT code generator for Cantrip bootstrap compiler
;;
;; Generates human-readable WAT (WASM text format) from Cantrip AST.
;; Output is written to the output buffer in memory.
;;
;; Code generation follows these principles:
;; - Folded form WAT (matches s-expression structure)
;; - All locals declared at function start
;; - Type annotations preserved in output

(module
  ;; Import memory and I/O
  (import "memory" "memory" (memory 16))
  (import "memory" "write_byte" (func $write_byte (param i32)))
  (import "memory" "write_string" (func $write_string (param i32)))
  (import "memory" "write_i32" (func $write_i32 (param i32)))
  (import "memory" "write_newline" (func $write_newline))
  (import "memory" "write_indent" (func $write_indent (param i32)))
  (import "memory" "reset_output" (func $reset_output))
  (import "memory" "get_output_len" (func $get_output_len (result i32)))
  (import "memory" "string_len" (func $string_len (param i32) (result i32)))
  (import "memory" "string_data" (func $string_data (param i32) (result i32)))
  (import "memory" "alloc" (func $alloc (param i32) (result i32)))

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
  (import "symbols" "SYM_DEFN" (global $SYM_DEFN i32))
  (import "symbols" "SYM_DEFTYPE" (global $SYM_DEFTYPE i32))
  (import "symbols" "SYM_LET" (global $SYM_LET i32))
  (import "symbols" "SYM_IF" (global $SYM_IF i32))
  (import "symbols" "SYM_FN" (global $SYM_FN i32))
  (import "symbols" "SYM_DO" (global $SYM_DO i32))
  (import "symbols" "SYM_ADD" (global $SYM_ADD i32))
  (import "symbols" "SYM_SUB" (global $SYM_SUB i32))
  (import "symbols" "SYM_MUL" (global $SYM_MUL i32))
  (import "symbols" "SYM_DIV" (global $SYM_DIV i32))
  (import "symbols" "SYM_LT" (global $SYM_LT i32))
  (import "symbols" "SYM_GT" (global $SYM_GT i32))
  (import "symbols" "SYM_LE" (global $SYM_LE i32))
  (import "symbols" "SYM_GE" (global $SYM_GE i32))
  (import "symbols" "SYM_EQ" (global $SYM_EQ i32))

  ;; Import type system
  (import "types" "parse_type" (func $parse_type (param i32) (result i32)))
  (import "types" "bind_type" (func $bind_type (param i32) (param i32)))
  (import "types" "lookup_type" (func $lookup_type (param i32) (result i32)))
  (import "types" "clear_env" (func $clear_env))
  (import "types" "TYPE_I32" (global $TYPE_I32 i32))
  (import "types" "TYPE_I64" (global $TYPE_I64 i32))
  (import "types" "TYPE_F32" (global $TYPE_F32 i32))
  (import "types" "TYPE_F64" (global $TYPE_F64 i32))
  (import "types" "TYPE_ERROR" (global $TYPE_ERROR i32))

  ;; AST node type constants
  (global $AST_NIL i32 (i32.const 0))
  (global $AST_CONS i32 (i32.const 1))
  (global $AST_SYMBOL i32 (i32.const 2))
  (global $AST_NUMBER i32 (i32.const 3))
  (global $AST_STRING i32 (i32.const 4))
  (global $AST_VECTOR i32 (i32.const 5))

  ;; ============================================================
  ;; Code Generator State
  ;; ============================================================

  ;; Current indentation level
  (global $indent_level (mut i32) (i32.const 0))

  ;; Error flag
  (global $codegen_error (mut i32) (i32.const 0))

  ;; Function parameter/local storage for current function
  ;; Simple array of [name_ptr, type] pairs
  (global $locals_ptr (mut i32) (i32.const 0))
  (global $locals_count (mut i32) (i32.const 0))
  (global $MAX_LOCALS i32 (i32.const 64))

  ;; Collected function definitions for module
  (global $funcs_ptr (mut i32) (i32.const 0))
  (global $funcs_count (mut i32) (i32.const 0))
  (global $MAX_FUNCS i32 (i32.const 256))

  ;; ============================================================
  ;; Output Helpers (T031)
  ;; ============================================================

  ;; Write a string literal byte by byte
  (func $write_str (param $ptr i32) (param $len i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $write
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (call $write_byte (i32.load8_u (i32.add (local.get $ptr) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $write)
      )
    )
  )

  ;; Write a cantrip string struct
  (func $write_cantrip_str (param $str i32)
    (call $write_str
      (call $string_data (local.get $str))
      (call $string_len (local.get $str)))
  )

  ;; Write indentation and content
  (func $emit_line (param $content_ptr i32) (param $content_len i32)
    (call $write_indent (global.get $indent_level))
    (call $write_str (local.get $content_ptr) (local.get $content_len))
    (call $write_newline)
  )

  ;; Increase indent
  (func $indent_inc
    (global.set $indent_level (i32.add (global.get $indent_level) (i32.const 1)))
  )

  ;; Decrease indent
  (func $indent_dec
    (if (i32.gt_s (global.get $indent_level) (i32.const 0))
      (then
        (global.set $indent_level (i32.sub (global.get $indent_level) (i32.const 1))))
    )
  )

  ;; ============================================================
  ;; WAT Type Emission
  ;; ============================================================

  ;; Emit WASM type name for Cantrip type
  (func $emit_wasm_type (param $type i32)
    (if (i32.eq (local.get $type) (global.get $TYPE_I32))
      (then
        (call $write_byte (i32.const 105))  ;; 'i'
        (call $write_byte (i32.const 51))   ;; '3'
        (call $write_byte (i32.const 50))   ;; '2'
        (return))
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_I64))
      (then
        (call $write_byte (i32.const 105))  ;; 'i'
        (call $write_byte (i32.const 54))   ;; '6'
        (call $write_byte (i32.const 52))   ;; '4'
        (return))
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_F32))
      (then
        (call $write_byte (i32.const 102))  ;; 'f'
        (call $write_byte (i32.const 51))   ;; '3'
        (call $write_byte (i32.const 50))   ;; '2'
        (return))
    )
    (if (i32.eq (local.get $type) (global.get $TYPE_F64))
      (then
        (call $write_byte (i32.const 102))  ;; 'f'
        (call $write_byte (i32.const 54))   ;; '6'
        (call $write_byte (i32.const 52))   ;; '4'
        (return))
    )
    ;; Unknown type - emit i32 as default
    (call $write_byte (i32.const 105))
    (call $write_byte (i32.const 51))
    (call $write_byte (i32.const 50))
  )

  ;; ============================================================
  ;; Module Header/Footer (T032, T042)
  ;; ============================================================

  ;; Emit module header
  (func $emit_module_header (export "emit_module_header")
    (call $reset_output)
    (global.set $indent_level (i32.const 0))

    ;; (module
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 109))  ;; 'm'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 100))  ;; 'd'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_newline)

    (call $indent_inc)
  )

  ;; Emit module footer and exports
  (func $emit_module_footer (export "emit_module_footer")
    (call $indent_dec)

    ;; Close module
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)
  )

  ;; ============================================================
  ;; Function Signature (T033)
  ;; ============================================================

  ;; Emit function signature: (func $name (param $p1 type) ... (result type)
  (func $emit_func_signature (export "emit_func_signature")
                             (param $name i32) (param $params i32) (param $result_type i32)
    (local $param_node i32)
    (local $param_name i32)
    (local $param_type i32)
    (local $data_ptr i32)
    (local $len i32)
    (local $i i32)

    (call $write_indent (global.get $indent_level))

    ;; (func $
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'

    ;; Function name
    (call $write_cantrip_str (local.get $name))

    ;; Parameters from vector [name type, name type, ...]
    (if (i32.eq (call $node_type (local.get $params)) (global.get $AST_VECTOR))
      (then
        (local.set $data_ptr (call $vector_data (local.get $params)))
        (local.set $len (call $vector_len (local.get $params)))
        (local.set $i (i32.const 0))

        (block $params_done
          (loop $emit_params
            ;; Need pairs of (name, type)
            (br_if $params_done (i32.ge_u (local.get $i) (local.get $len)))
            (br_if $params_done (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $len)))

            ;; Get name and type nodes
            (local.set $param_name
              (i32.load (i32.add (local.get $data_ptr) (i32.mul (local.get $i) (i32.const 4)))))
            (local.set $param_type
              (i32.load (i32.add (local.get $data_ptr) (i32.mul (i32.add (local.get $i) (i32.const 1)) (i32.const 4)))))

            ;; Emit (param $name type)
            (call $write_byte (i32.const 32))   ;; ' '
            (call $write_byte (i32.const 40))   ;; '('
            (call $write_byte (i32.const 112))  ;; 'p'
            (call $write_byte (i32.const 97))   ;; 'a'
            (call $write_byte (i32.const 114))  ;; 'r'
            (call $write_byte (i32.const 97))   ;; 'a'
            (call $write_byte (i32.const 109))  ;; 'm'
            (call $write_byte (i32.const 32))   ;; ' '
            (call $write_byte (i32.const 36))   ;; '$'
            (call $write_cantrip_str (call $get_symbol_name (local.get $param_name)))
            (call $write_byte (i32.const 32))   ;; ' '
            (call $emit_wasm_type (call $parse_type (local.get $param_type)))
            (call $write_byte (i32.const 41))   ;; ')'

            ;; Bind parameter in type environment
            (call $bind_type
              (call $get_symbol_name (local.get $param_name))
              (call $parse_type (local.get $param_type)))

            ;; Next pair (skip comma placeholder if present)
            (local.set $i (i32.add (local.get $i) (i32.const 2)))
            (br $emit_params)
          )
        )
      )
    )

    ;; Result type
    (if (i32.ne (local.get $result_type) (i32.const 0))
      (then
        (call $write_byte (i32.const 32))   ;; ' '
        (call $write_byte (i32.const 40))   ;; '('
        (call $write_byte (i32.const 114))  ;; 'r'
        (call $write_byte (i32.const 101))  ;; 'e'
        (call $write_byte (i32.const 115))  ;; 's'
        (call $write_byte (i32.const 117))  ;; 'u'
        (call $write_byte (i32.const 108))  ;; 'l'
        (call $write_byte (i32.const 116))  ;; 't'
        (call $write_byte (i32.const 32))   ;; ' '
        (call $emit_wasm_type (local.get $result_type))
        (call $write_byte (i32.const 41))   ;; ')'
      )
    )

    (call $write_newline)
    (call $indent_inc)
  )

  ;; ============================================================
  ;; Literal Emission (T034)
  ;; ============================================================

  ;; Emit an i32 constant
  (func $emit_literal (export "emit_literal") (param $value i32) (param $type i32)
    ;; (i32.const N) or similar
    (call $write_byte (i32.const 40))   ;; '('
    (call $emit_wasm_type (local.get $type))
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_i32 (local.get $value))
    (call $write_byte (i32.const 41))   ;; ')'
  )

  ;; ============================================================
  ;; Local Variables (T035)
  ;; ============================================================

  ;; Emit local.get
  (func $emit_local_get (export "emit_local_get") (param $name i32)
    ;; (local.get $name)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 103))  ;; 'g'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_cantrip_str (local.get $name))
    (call $write_byte (i32.const 41))   ;; ')'
  )

  ;; Emit local.set
  (func $emit_local_set (export "emit_local_set") (param $name i32)
    ;; (local.set $name
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_cantrip_str (local.get $name))
    (call $write_byte (i32.const 32))   ;; ' '
    ;; Value expression follows, then close paren
  )

  ;; Emit local declaration
  (func $emit_local_decl (param $name i32) (param $type i32)
    (call $write_indent (global.get $indent_level))
    ;; (local $name type)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_cantrip_str (local.get $name))
    (call $write_byte (i32.const 32))   ;; ' '
    (call $emit_wasm_type (local.get $type))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)
  )

  ;; ============================================================
  ;; Binary Operations (T036)
  ;; ============================================================

  ;; Emit binary operation
  (func $emit_binop (export "emit_binop") (param $op_sym i32) (param $type i32)
    ;; (type.op
    (call $write_byte (i32.const 40))   ;; '('
    (call $emit_wasm_type (local.get $type))
    (call $write_byte (i32.const 46))   ;; '.'

    ;; Operation name based on symbol
    (if (i32.eq (local.get $op_sym) (global.get $SYM_ADD))
      (then
        (call $write_byte (i32.const 97))   ;; 'a'
        (call $write_byte (i32.const 100))  ;; 'd'
        (call $write_byte (i32.const 100))  ;; 'd'
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_SUB))
      (then
        (call $write_byte (i32.const 115))  ;; 's'
        (call $write_byte (i32.const 117))  ;; 'u'
        (call $write_byte (i32.const 98))   ;; 'b'
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_MUL))
      (then
        (call $write_byte (i32.const 109))  ;; 'm'
        (call $write_byte (i32.const 117))  ;; 'u'
        (call $write_byte (i32.const 108))  ;; 'l'
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_DIV))
      (then
        ;; div_s for signed integers, div for floats
        (if (i32.or
              (i32.eq (local.get $type) (global.get $TYPE_I32))
              (i32.eq (local.get $type) (global.get $TYPE_I64)))
          (then
            (call $write_byte (i32.const 100))  ;; 'd'
            (call $write_byte (i32.const 105))  ;; 'i'
            (call $write_byte (i32.const 118))  ;; 'v'
            (call $write_byte (i32.const 95))   ;; '_'
            (call $write_byte (i32.const 115))  ;; 's'
          )
          (else
            (call $write_byte (i32.const 100))  ;; 'd'
            (call $write_byte (i32.const 105))  ;; 'i'
            (call $write_byte (i32.const 118))  ;; 'v'
          )
        )
      )
    )

    (call $write_byte (i32.const 32))   ;; ' '
    ;; Operands follow
  )

  ;; ============================================================
  ;; Comparison Operations (T037)
  ;; ============================================================

  ;; Emit comparison operation
  (func $emit_comparison (export "emit_comparison") (param $op_sym i32) (param $type i32)
    ;; (type.op
    (call $write_byte (i32.const 40))   ;; '('
    (call $emit_wasm_type (local.get $type))
    (call $write_byte (i32.const 46))   ;; '.'

    ;; For integers, use signed comparisons
    (if (i32.eq (local.get $op_sym) (global.get $SYM_LT))
      (then
        (if (i32.or
              (i32.eq (local.get $type) (global.get $TYPE_I32))
              (i32.eq (local.get $type) (global.get $TYPE_I64)))
          (then
            (call $write_byte (i32.const 108))  ;; 'l'
            (call $write_byte (i32.const 116))  ;; 't'
            (call $write_byte (i32.const 95))   ;; '_'
            (call $write_byte (i32.const 115))  ;; 's'
          )
          (else
            (call $write_byte (i32.const 108))  ;; 'l'
            (call $write_byte (i32.const 116))  ;; 't'
          )
        )
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_GT))
      (then
        (if (i32.or
              (i32.eq (local.get $type) (global.get $TYPE_I32))
              (i32.eq (local.get $type) (global.get $TYPE_I64)))
          (then
            (call $write_byte (i32.const 103))  ;; 'g'
            (call $write_byte (i32.const 116))  ;; 't'
            (call $write_byte (i32.const 95))   ;; '_'
            (call $write_byte (i32.const 115))  ;; 's'
          )
          (else
            (call $write_byte (i32.const 103))  ;; 'g'
            (call $write_byte (i32.const 116))  ;; 't'
          )
        )
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_LE))
      (then
        (if (i32.or
              (i32.eq (local.get $type) (global.get $TYPE_I32))
              (i32.eq (local.get $type) (global.get $TYPE_I64)))
          (then
            (call $write_byte (i32.const 108))  ;; 'l'
            (call $write_byte (i32.const 101))  ;; 'e'
            (call $write_byte (i32.const 95))   ;; '_'
            (call $write_byte (i32.const 115))  ;; 's'
          )
          (else
            (call $write_byte (i32.const 108))  ;; 'l'
            (call $write_byte (i32.const 101))  ;; 'e'
          )
        )
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_GE))
      (then
        (if (i32.or
              (i32.eq (local.get $type) (global.get $TYPE_I32))
              (i32.eq (local.get $type) (global.get $TYPE_I64)))
          (then
            (call $write_byte (i32.const 103))  ;; 'g'
            (call $write_byte (i32.const 101))  ;; 'e'
            (call $write_byte (i32.const 95))   ;; '_'
            (call $write_byte (i32.const 115))  ;; 's'
          )
          (else
            (call $write_byte (i32.const 103))  ;; 'g'
            (call $write_byte (i32.const 101))  ;; 'e'
          )
        )
      )
    )
    (if (i32.eq (local.get $op_sym) (global.get $SYM_EQ))
      (then
        (call $write_byte (i32.const 101))  ;; 'e'
        (call $write_byte (i32.const 113))  ;; 'q'
      )
    )

    (call $write_byte (i32.const 32))   ;; ' '
    ;; Operands follow
  )

  ;; ============================================================
  ;; Control Flow (T038)
  ;; ============================================================

  ;; Emit if expression
  ;; (if (result type) cond then else)
  (func $emit_if_start (export "emit_if_start") (param $result_type i32)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 32))   ;; ' '

    ;; Result type
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $emit_wasm_type (local.get $result_type))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '
  )

  ;; Emit then branch
  (func $emit_if_then (export "emit_if_then")
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 104))  ;; 'h'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 32))   ;; ' '
  )

  ;; Emit else branch
  (func $emit_if_else (export "emit_if_else")
    (call $write_byte (i32.const 41))   ;; ')' close then
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 32))   ;; ' '
  )

  ;; Close if expression
  (func $emit_if_end (export "emit_if_end")
    (call $write_byte (i32.const 41))   ;; ')' close else
    (call $write_byte (i32.const 41))   ;; ')' close if
  )

  ;; ============================================================
  ;; Function Calls (T040)
  ;; ============================================================

  ;; Emit function call start
  (func $emit_call (export "emit_call") (param $func_name i32)
    ;; (call $name
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_cantrip_str (local.get $func_name))
    (call $write_byte (i32.const 32))   ;; ' '
    ;; Arguments follow
  )

  ;; ============================================================
  ;; Function Definition (T041)
  ;; ============================================================

  ;; Emit complete function definition
  ;; Takes: name (string), params (vector), result_type_node, body
  (func $emit_defn (export "emit_defn")
                   (param $name_node i32) (param $params i32)
                   (param $result_type i32) (param $body i32)
    (local $func_name i32)

    ;; Clear type environment for new function
    (call $clear_env)

    ;; Get function name
    (local.set $func_name (call $get_symbol_name (local.get $name_node)))

    ;; Emit signature
    (call $emit_func_signature
      (local.get $func_name)
      (local.get $params)
      (local.get $result_type))

    ;; Emit body expression
    (call $write_indent (global.get $indent_level))
    (call $emit_expr (local.get $body))
    (call $write_byte (i32.const 41))   ;; ')' close func
    (call $write_newline)

    (call $indent_dec)
    (call $write_newline)
  )

  ;; ============================================================
  ;; Export Declaration
  ;; ============================================================

  ;; Emit export declaration
  (func $emit_export (export "emit_export") (param $name i32)
    (call $write_indent (global.get $indent_level))
    ;; (export "name" (func $name))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 120))  ;; 'x'
    (call $write_byte (i32.const 112))  ;; 'p'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 34))   ;; '"'
    (call $write_cantrip_str (local.get $name))
    (call $write_byte (i32.const 34))   ;; '"'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_cantrip_str (local.get $name))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)
  )

  ;; ============================================================
  ;; Expression Compilation
  ;; ============================================================

  ;; Main expression emitter
  ;; Recursively compiles an AST node to WAT
  (func $emit_expr (export "emit_expr") (param $node i32) (result i32)
    (local $type i32)
    (local $head i32)
    (local $sym_id i32)
    (local $name_ptr i32)
    (local $arg1 i32)
    (local $arg2 i32)
    (local $arg3 i32)
    (local $arg1_type i32)

    (local.set $type (call $node_type (local.get $node)))

    ;; NIL - shouldn't happen in expression position
    (if (i32.eq (local.get $type) (global.get $AST_NIL))
      (then
        ;; Emit i32.const 0 as placeholder
        (call $emit_literal (i32.const 0) (global.get $TYPE_I32))
        (return (global.get $TYPE_I32)))
    )

    ;; NUMBER - emit literal
    (if (i32.eq (local.get $type) (global.get $AST_NUMBER))
      (then
        (call $emit_literal (call $number_value (local.get $node)) (global.get $TYPE_I32))
        (return (global.get $TYPE_I32)))
    )

    ;; SYMBOL - emit local.get
    (if (i32.eq (local.get $type) (global.get $AST_SYMBOL))
      (then
        (local.set $name_ptr (call $get_symbol_name (local.get $node)))
        (call $emit_local_get (local.get $name_ptr))
        (return (call $lookup_type (local.get $name_ptr))))
    )

    ;; CONS (list) - function call or special form
    (if (i32.eq (local.get $type) (global.get $AST_CONS))
      (then
        (local.set $head (call $car (local.get $node)))

        ;; Check if head is a symbol (operator or function name)
        (if (i32.eq (call $node_type (local.get $head)) (global.get $AST_SYMBOL))
          (then
            (local.set $name_ptr (call $get_symbol_name (local.get $head)))
            (local.set $sym_id (call $intern_symbol (local.get $name_ptr)))

            ;; Check for special forms first
            (if (i32.eq (local.get $sym_id) (global.get $SYM_IF))
              (then
                (return (call $emit_if_expr (local.get $node))))
            )

            (if (i32.eq (local.get $sym_id) (global.get $SYM_LET))
              (then
                (return (call $emit_let_expr (local.get $node))))
            )

            ;; Check for binary operators
            (if (i32.or
                  (i32.or
                    (i32.eq (local.get $sym_id) (global.get $SYM_ADD))
                    (i32.eq (local.get $sym_id) (global.get $SYM_SUB)))
                  (i32.or
                    (i32.eq (local.get $sym_id) (global.get $SYM_MUL))
                    (i32.eq (local.get $sym_id) (global.get $SYM_DIV))))
              (then
                ;; Get arguments
                (local.set $arg1 (call $car (call $cdr (local.get $node))))
                (local.set $arg2 (call $car (call $cdr (call $cdr (local.get $node)))))

                ;; Emit first arg to determine type
                (call $emit_binop (local.get $sym_id) (global.get $TYPE_I32))
                (local.set $arg1_type (call $emit_expr (local.get $arg1)))
                (call $write_byte (i32.const 32))  ;; ' '
                (drop (call $emit_expr (local.get $arg2)))
                (call $write_byte (i32.const 41))  ;; ')'
                (return (local.get $arg1_type)))
            )

            ;; Check for comparison operators
            (if (i32.or
                  (i32.or
                    (i32.eq (local.get $sym_id) (global.get $SYM_LT))
                    (i32.eq (local.get $sym_id) (global.get $SYM_GT)))
                  (i32.or
                    (i32.or
                      (i32.eq (local.get $sym_id) (global.get $SYM_LE))
                      (i32.eq (local.get $sym_id) (global.get $SYM_GE)))
                    (i32.eq (local.get $sym_id) (global.get $SYM_EQ))))
              (then
                (local.set $arg1 (call $car (call $cdr (local.get $node))))
                (local.set $arg2 (call $car (call $cdr (call $cdr (local.get $node)))))

                (call $emit_comparison (local.get $sym_id) (global.get $TYPE_I32))
                (drop (call $emit_expr (local.get $arg1)))
                (call $write_byte (i32.const 32))
                (drop (call $emit_expr (local.get $arg2)))
                (call $write_byte (i32.const 41))
                (return (global.get $TYPE_I32)))  ;; Comparisons return i32 (bool)
            )

            ;; Otherwise, it's a function call
            (call $emit_call (local.get $name_ptr))
            (local.set $arg1_type (call $emit_call_args (call $cdr (local.get $node))))
            (call $write_byte (i32.const 41))  ;; ')'
            ;; For now, assume functions return i32
            (return (global.get $TYPE_I32))
          )
        )

        ;; Non-symbol head - error
        (global.set $codegen_error (i32.const 1))
        (return (global.get $TYPE_ERROR))
      )
    )

    ;; Unknown node type
    (global.set $codegen_error (i32.const 2))
    (global.get $TYPE_ERROR)
  )

  ;; Emit function call arguments
  (func $emit_call_args (param $args i32) (result i32)
    (local $first i32)

    (local.set $first (i32.const 1))

    (block $done
      (loop $emit
        ;; Check for end of list
        (br_if $done (i32.eq (call $node_type (local.get $args)) (global.get $AST_NIL)))

        ;; Space between args (not before first)
        (if (i32.eqz (local.get $first))
          (then (call $write_byte (i32.const 32)))
        )
        (local.set $first (i32.const 0))

        ;; Emit argument
        (drop (call $emit_expr (call $car (local.get $args))))

        ;; Next argument
        (local.set $args (call $cdr (local.get $args)))
        (br $emit)
      )
    )

    (global.get $TYPE_I32)
  )

  ;; ============================================================
  ;; Let Expression (T039)
  ;; ============================================================

  ;; Emit let expression
  ;; (let [x val, y val2] body) ->
  ;;   (local.set $x val) (local.set $y val2) body
  ;; Note: In WASM, we need locals declared at function start,
  ;; so let bindings become local.set/get at use site
  (func $emit_let_expr (param $node i32) (result i32)
    (local $bindings i32)
    (local $body i32)
    (local $data_ptr i32)
    (local $len i32)
    (local $i i32)
    (local $var_name i32)
    (local $var_value i32)
    (local $var_type i32)
    (local $body_type i32)

    ;; Get bindings vector and body
    ;; (let [bindings...] body)
    (local.set $bindings (call $car (call $cdr (local.get $node))))
    (local.set $body (call $car (call $cdr (call $cdr (local.get $node)))))

    ;; Bindings must be a vector
    (if (i32.ne (call $node_type (local.get $bindings)) (global.get $AST_VECTOR))
      (then
        (global.set $codegen_error (i32.const 3))
        (return (global.get $TYPE_ERROR)))
    )

    (local.set $data_ptr (call $vector_data (local.get $bindings)))
    (local.set $len (call $vector_len (local.get $bindings)))

    ;; Process bindings in pairs [name value, name value, ...]
    (local.set $i (i32.const 0))
    (block $bindings_done
      (loop $process_binding
        (br_if $bindings_done (i32.ge_u (local.get $i) (local.get $len)))
        (br_if $bindings_done (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $len)))

        ;; Get name and value
        (local.set $var_name
          (i32.load (i32.add (local.get $data_ptr) (i32.mul (local.get $i) (i32.const 4)))))
        (local.set $var_value
          (i32.load (i32.add (local.get $data_ptr) (i32.mul (i32.add (local.get $i) (i32.const 1)) (i32.const 4)))))

        ;; Emit local.set
        (call $emit_local_set (call $get_symbol_name (local.get $var_name)))
        (local.set $var_type (call $emit_expr (local.get $var_value)))
        (call $write_byte (i32.const 41))  ;; ')' close local.set
        (call $write_byte (i32.const 32))  ;; ' '

        ;; Bind type in environment
        (call $bind_type
          (call $get_symbol_name (local.get $var_name))
          (local.get $var_type))

        ;; Next pair
        (local.set $i (i32.add (local.get $i) (i32.const 2)))
        (br $process_binding)
      )
    )

    ;; Emit body
    (local.set $body_type (call $emit_expr (local.get $body)))

    (local.get $body_type)
  )

  ;; ============================================================
  ;; If Expression (T038 continued)
  ;; ============================================================

  ;; Emit if expression
  ;; (if cond then else)
  (func $emit_if_expr (param $node i32) (result i32)
    (local $cond i32)
    (local $then_branch i32)
    (local $else_branch i32)
    (local $result_type i32)

    ;; Get parts
    (local.set $cond (call $car (call $cdr (local.get $node))))
    (local.set $then_branch (call $car (call $cdr (call $cdr (local.get $node)))))
    (local.set $else_branch (call $car (call $cdr (call $cdr (call $cdr (local.get $node))))))

    ;; Assume result type is i32 for bootstrap
    (local.set $result_type (global.get $TYPE_I32))

    ;; Emit if structure
    (call $emit_if_start (local.get $result_type))
    (drop (call $emit_expr (local.get $cond)))
    (call $write_byte (i32.const 32))

    (call $emit_if_then)
    (local.set $result_type (call $emit_expr (local.get $then_branch)))

    (call $emit_if_else)
    (drop (call $emit_expr (local.get $else_branch)))

    (call $emit_if_end)

    (local.get $result_type)
  )

  ;; ============================================================
  ;; Error Handling
  ;; ============================================================

  (func $has_codegen_error (export "has_codegen_error") (result i32)
    (i32.ne (global.get $codegen_error) (i32.const 0))
  )

  (func $get_codegen_error (export "get_codegen_error") (result i32)
    (global.get $codegen_error)
  )

  (func $clear_codegen_error (export "clear_codegen_error")
    (global.set $codegen_error (i32.const 0))
  )
)

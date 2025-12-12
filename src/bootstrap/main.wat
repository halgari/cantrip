;; main.wat - Entry point for Cantrip bootstrap compiler
;;
;; This module ties together all compiler components and provides
;; the main compile() function exported to the host.
;;
;; Memory Layout:
;;   0x00000 - 0x0FFFF: Input buffer (64KB source code from host)
;;   0x10000 - 0x2FFFF: Output buffer (128KB WAT output to host)
;;   0x30000+:          Heap (IR nodes, symbol table, etc.)

(module
  ;; ============================================================
  ;; Memory
  ;; ============================================================

  ;; Shared memory for all modules
  (memory (export "memory") 16)  ;; 16 pages = 1MB

  ;; ============================================================
  ;; Constants
  ;; ============================================================

  (global $INPUT_START i32 (i32.const 0x00000))
  (global $INPUT_SIZE i32 (i32.const 0x10000))    ;; 64KB
  (global $OUTPUT_START i32 (i32.const 0x10000))
  (global $OUTPUT_SIZE i32 (i32.const 0x20000))   ;; 128KB
  (global $HEAP_START i32 (i32.const 0x30000))

  ;; ============================================================
  ;; State
  ;; ============================================================

  ;; Heap allocation pointer
  (global $heap_ptr (mut i32) (i32.const 0x30000))

  ;; Input position and length
  (global $input_pos (mut i32) (i32.const 0))
  (global $input_len (mut i32) (i32.const 0))

  ;; Output position
  (global $output_pos (mut i32) (i32.const 0x10000))

  ;; Error state
  (global $error_code (mut i32) (i32.const 0))
  (global $error_line (mut i32) (i32.const 0))
  (global $error_col (mut i32) (i32.const 0))

  ;; AST node type constants
  (global $AST_NIL i32 (i32.const 0))
  (global $AST_CONS i32 (i32.const 1))
  (global $AST_SYMBOL i32 (i32.const 2))
  (global $AST_NUMBER i32 (i32.const 3))
  (global $AST_STRING i32 (i32.const 4))
  (global $AST_VECTOR i32 (i32.const 5))

  ;; Type constants
  (global $TYPE_I32 i32 (i32.const 1))
  (global $TYPE_I64 i32 (i32.const 2))
  (global $TYPE_F32 i32 (i32.const 3))
  (global $TYPE_F64 i32 (i32.const 4))
  (global $TYPE_ANY i32 (i32.const 5))

  ;; Symbol IDs (initialized at startup)
  (global $SYM_DEFN (mut i32) (i32.const 0))
  (global $SYM_DEFTYPE (mut i32) (i32.const 0))
  (global $SYM_LET (mut i32) (i32.const 0))
  (global $SYM_IF (mut i32) (i32.const 0))
  (global $SYM_FN (mut i32) (i32.const 0))
  (global $SYM_DO (mut i32) (i32.const 0))

  ;; ============================================================
  ;; Memory Management
  ;; ============================================================

  ;; Allocate bytes from heap
  (func $alloc (export "alloc") (param $size i32) (result i32)
    (local $ptr i32)

    ;; Save current pointer
    (local.set $ptr (global.get $heap_ptr))

    ;; Align to 4 bytes
    (local.set $size
      (i32.and
        (i32.add (local.get $size) (i32.const 3))
        (i32.const -4)))

    ;; Bump pointer
    (global.set $heap_ptr
      (i32.add (global.get $heap_ptr) (local.get $size)))

    (local.get $ptr)
  )

  ;; Reset heap
  (func $heap_reset (export "heap_reset")
    (global.set $heap_ptr (global.get $HEAP_START))
  )

  ;; ============================================================
  ;; Input/Output
  ;; ============================================================

  ;; Read byte from input
  (func $read_byte (export "read_byte") (result i32)
    (local $byte i32)

    (if (result i32)
      (i32.ge_u (global.get $input_pos) (global.get $input_len))
      (then (i32.const -1))
      (else
        (local.set $byte
          (i32.load8_u (i32.add (global.get $INPUT_START) (global.get $input_pos))))
        (global.set $input_pos (i32.add (global.get $input_pos) (i32.const 1)))
        (local.get $byte)
      )
    )
  )

  ;; Peek at current input byte
  (func $peek_byte (export "peek_byte") (result i32)
    (if (result i32)
      (i32.ge_u (global.get $input_pos) (global.get $input_len))
      (then (i32.const -1))
      (else
        (i32.load8_u (i32.add (global.get $INPUT_START) (global.get $input_pos)))
      )
    )
  )

  ;; Peek ahead n bytes
  (func $peek_byte_ahead (export "peek_byte_ahead") (param $n i32) (result i32)
    (local $pos i32)
    (local.set $pos (i32.add (global.get $input_pos) (local.get $n)))
    (if (result i32)
      (i32.ge_u (local.get $pos) (global.get $input_len))
      (then (i32.const -1))
      (else
        (i32.load8_u (i32.add (global.get $INPUT_START) (local.get $pos)))
      )
    )
  )

  ;; Get/set input position
  (func $get_input_pos (export "get_input_pos") (result i32)
    (global.get $input_pos)
  )

  (func $set_input_pos (export "set_input_pos") (param $pos i32)
    (global.set $input_pos (local.get $pos))
  )

  ;; Write byte to output
  (func $write_byte (export "write_byte") (param $byte i32)
    (if (i32.lt_u (global.get $output_pos) (i32.add (global.get $OUTPUT_START) (global.get $OUTPUT_SIZE)))
      (then
        (i32.store8 (global.get $output_pos) (local.get $byte))
        (global.set $output_pos (i32.add (global.get $output_pos) (i32.const 1)))
      )
    )
  )

  ;; Write string from heap (format: [len][bytes...])
  (func $write_string (export "write_string") (param $str i32)
    (local $len i32)
    (local $i i32)

    (local.set $len (i32.load (local.get $str)))
    (local.set $i (i32.const 0))

    (block $done
      (loop $write
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (call $write_byte
          (i32.load8_u (i32.add (i32.add (local.get $str) (i32.const 4)) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $write)
      )
    )
  )

  ;; Write i32 as decimal
  (func $write_i32 (export "write_i32") (param $n i32)
    (local $digit i32)
    (local $divisor i32)
    (local $started i32)

    ;; Handle negative
    (if (i32.lt_s (local.get $n) (i32.const 0))
      (then
        (call $write_byte (i32.const 45))  ;; '-'
        (local.set $n (i32.sub (i32.const 0) (local.get $n)))
      )
    )

    ;; Handle zero
    (if (i32.eqz (local.get $n))
      (then
        (call $write_byte (i32.const 48))  ;; '0'
        (return)
      )
    )

    (local.set $divisor (i32.const 1000000000))
    (local.set $started (i32.const 0))

    (block $done
      (loop $digits
        (br_if $done (i32.eqz (local.get $divisor)))
        (local.set $digit (i32.div_u (local.get $n) (local.get $divisor)))
        (if (i32.or (local.get $started) (i32.gt_u (local.get $digit) (i32.const 0)))
          (then
            (call $write_byte (i32.add (i32.const 48) (local.get $digit)))
            (local.set $started (i32.const 1))
          )
        )
        (local.set $n (i32.rem_u (local.get $n) (local.get $divisor)))
        (local.set $divisor (i32.div_u (local.get $divisor) (i32.const 10)))
        (br $digits)
      )
    )
  )

  ;; Write newline
  (func $write_newline (export "write_newline")
    (call $write_byte (i32.const 10))
  )

  ;; Write indentation
  (func $write_indent (export "write_indent") (param $level i32)
    (local $i i32)
    (local.set $i (i32.const 0))
    (block $done
      (loop $spaces
        (br_if $done (i32.ge_u (local.get $i) (local.get $level)))
        (call $write_byte (i32.const 32))  ;; ' '
        (call $write_byte (i32.const 32))  ;; ' '
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $spaces)
      )
    )
  )

  ;; Reset output
  (func $reset_output (export "reset_output")
    (global.set $output_pos (global.get $OUTPUT_START))
  )

  ;; Get output length
  (func $get_output_len (export "get_output_len") (result i32)
    (i32.sub (global.get $output_pos) (global.get $OUTPUT_START))
  )

  ;; ============================================================
  ;; String Utilities
  ;; ============================================================

  ;; Make a string: allocates [len][bytes...]
  (func $make_string (export "make_string") (param $len i32) (result i32)
    (local $ptr i32)
    (local.set $ptr (call $alloc (i32.add (i32.const 4) (local.get $len))))
    (i32.store (local.get $ptr) (local.get $len))
    (local.get $ptr)
  )

  ;; Get string length
  (func $string_len (export "string_len") (param $str i32) (result i32)
    (i32.load (local.get $str))
  )

  ;; Get string data pointer
  (func $string_data (export "string_data") (param $str i32) (result i32)
    (i32.add (local.get $str) (i32.const 4))
  )

  ;; Compare strings
  (func $string_eq (export "string_eq") (param $s1 i32) (param $s2 i32) (result i32)
    (local $len1 i32)
    (local $len2 i32)
    (local $i i32)

    (local.set $len1 (i32.load (local.get $s1)))
    (local.set $len2 (i32.load (local.get $s2)))

    (if (i32.ne (local.get $len1) (local.get $len2))
      (then (return (i32.const 0)))
    )

    (local.set $i (i32.const 0))
    (block $done
      (loop $cmp
        (br_if $done (i32.ge_u (local.get $i) (local.get $len1)))
        (if (i32.ne
              (i32.load8_u (i32.add (i32.add (local.get $s1) (i32.const 4)) (local.get $i)))
              (i32.load8_u (i32.add (i32.add (local.get $s2) (i32.const 4)) (local.get $i))))
          (then (return (i32.const 0)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $cmp)
      )
    )
    (i32.const 1)
  )

  ;; Copy string from input buffer to heap
  (func $copy_input_string (export "copy_input_string") (param $start i32) (param $end i32) (result i32)
    (local $len i32)
    (local $str i32)
    (local $i i32)

    (local.set $len (i32.sub (local.get $end) (local.get $start)))
    (local.set $str (call $make_string (local.get $len)))

    (local.set $i (i32.const 0))
    (block $done
      (loop $copy
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store8
          (i32.add (i32.add (local.get $str) (i32.const 4)) (local.get $i))
          (i32.load8_u (i32.add (i32.add (global.get $INPUT_START) (local.get $start)) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )
    (local.get $str)
  )

  ;; ============================================================
  ;; Symbol Table (embedded)
  ;; ============================================================

  (global $symbol_table (mut i32) (i32.const 0))
  (global $symbol_count (mut i32) (i32.const 0))
  (global $MAX_SYMBOLS i32 (i32.const 1024))

  ;; Create keyword string (up to 7 chars)
  (func $make_keyword (param $b0 i32) (param $b1 i32) (param $b2 i32) (param $b3 i32)
                      (param $b4 i32) (param $b5 i32) (param $b6 i32) (param $len i32)
                      (result i32)
    (local $str i32)
    (local.set $str (call $make_string (local.get $len)))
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

  ;; Intern symbol
  (func $intern_symbol (export "intern_symbol") (param $name_ptr i32) (result i32)
    (local $i i32)
    (local $entry_ptr i32)
    (local $existing i32)

    (local.set $i (i32.const 0))
    (block $found
      (loop $search
        (br_if $found (i32.ge_u (local.get $i) (global.get $symbol_count)))
        (local.set $entry_ptr
          (i32.add (global.get $symbol_table) (i32.mul (local.get $i) (i32.const 4))))
        (local.set $existing (i32.load (local.get $entry_ptr)))
        (if (call $string_eq (local.get $name_ptr) (local.get $existing))
          (then (return (local.get $i)))
        )
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $search)
      )
    )

    ;; Add new symbol
    (local.set $i (global.get $symbol_count))
    (if (i32.ge_u (local.get $i) (global.get $MAX_SYMBOLS))
      (then (return (i32.const -1)))
    )
    (local.set $entry_ptr
      (i32.add (global.get $symbol_table) (i32.mul (local.get $i) (i32.const 4))))
    (i32.store (local.get $entry_ptr) (local.get $name_ptr))
    (global.set $symbol_count (i32.add (global.get $symbol_count) (i32.const 1)))
    (local.get $i)
  )

  ;; Get symbol name from ID
  (func $symbol_name_from_id (export "symbol_name") (param $id i32) (result i32)
    (if (i32.ge_u (local.get $id) (global.get $symbol_count))
      (then (return (i32.const 0)))
    )
    (i32.load (i32.add (global.get $symbol_table) (i32.mul (local.get $id) (i32.const 4))))
  )

  ;; Initialize symbol table
  (func $init_symbols
    ;; Allocate symbol table
    (global.set $symbol_table
      (call $alloc (i32.mul (global.get $MAX_SYMBOLS) (i32.const 4))))
    (global.set $symbol_count (i32.const 0))

    ;; Pre-intern keywords
    ;; defn
    (global.set $SYM_DEFN
      (call $intern_symbol
        (call $make_keyword
          (i32.const 100) (i32.const 101) (i32.const 102) (i32.const 110)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 4))))
    ;; let
    (global.set $SYM_LET
      (call $intern_symbol
        (call $make_keyword
          (i32.const 108) (i32.const 101) (i32.const 116) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))
    ;; if
    (global.set $SYM_IF
      (call $intern_symbol
        (call $make_keyword
          (i32.const 105) (i32.const 102) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))
    ;; do = d(100), o(111)
    (global.set $SYM_DO
      (call $intern_symbol
        (call $make_keyword
          (i32.const 100) (i32.const 111) (i32.const 0) (i32.const 0)
          (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))
  )

  ;; ============================================================
  ;; Lexer (embedded - simplified)
  ;; ============================================================

  (global $line (mut i32) (i32.const 1))
  (global $col (mut i32) (i32.const 1))
  (global $token_type (mut i32) (i32.const 0))
  (global $token_value (mut i32) (i32.const 0))

  ;; Token types
  (global $TOK_EOF i32 (i32.const 0))
  (global $TOK_LPAREN i32 (i32.const 1))
  (global $TOK_RPAREN i32 (i32.const 2))
  (global $TOK_LBRACKET i32 (i32.const 3))
  (global $TOK_RBRACKET i32 (i32.const 4))
  (global $TOK_SYMBOL i32 (i32.const 5))
  (global $TOK_NUMBER i32 (i32.const 6))
  (global $TOK_STRING i32 (i32.const 7))

  ;; Character predicates
  (func $is_whitespace (param $c i32) (result i32)
    (i32.or
      (i32.or (i32.eq (local.get $c) (i32.const 32)) (i32.eq (local.get $c) (i32.const 9)))
      (i32.or (i32.eq (local.get $c) (i32.const 10)) (i32.eq (local.get $c) (i32.const 13))))
  )

  (func $is_digit (param $c i32) (result i32)
    (i32.and
      (i32.ge_u (local.get $c) (i32.const 48))
      (i32.le_u (local.get $c) (i32.const 57)))
  )

  (func $is_symbol_start (param $c i32) (result i32)
    (i32.or
      (i32.and (i32.ge_u (local.get $c) (i32.const 65)) (i32.le_u (local.get $c) (i32.const 90)))
      (i32.or
        (i32.and (i32.ge_u (local.get $c) (i32.const 97)) (i32.le_u (local.get $c) (i32.const 122)))
        (i32.or
          (i32.or
            (i32.eq (local.get $c) (i32.const 95))   ;; '_'
            (i32.eq (local.get $c) (i32.const 45)))  ;; '-'
          (i32.or
            (i32.or
              (i32.eq (local.get $c) (i32.const 43))   ;; '+'
              (i32.eq (local.get $c) (i32.const 42)))  ;; '*'
            (i32.or
              (i32.or
                (i32.eq (local.get $c) (i32.const 47))   ;; '/'
                (i32.eq (local.get $c) (i32.const 60)))  ;; '<'
              (i32.or
                (i32.eq (local.get $c) (i32.const 62))   ;; '>'
                (i32.eq (local.get $c) (i32.const 61)))))))) ;; '='
  )

  (func $is_symbol_char (param $c i32) (result i32)
    (i32.or (call $is_symbol_start (local.get $c)) (call $is_digit (local.get $c)))
  )

  ;; Skip whitespace and comments
  (func $skip_ws
    (local $c i32)
    (block $done
      (loop $skip
        (local.set $c (call $peek_byte))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))

        ;; Skip whitespace
        (if (call $is_whitespace (local.get $c))
          (then
            (if (i32.eq (local.get $c) (i32.const 10))
              (then
                (global.set $line (i32.add (global.get $line) (i32.const 1)))
                (global.set $col (i32.const 1)))
              (else
                (global.set $col (i32.add (global.get $col) (i32.const 1))))
            )
            (drop (call $read_byte))
            (br $skip))
        )

        ;; Skip comment
        (if (i32.eq (local.get $c) (i32.const 59))  ;; ';'
          (then
            (block $eol
              (loop $comment
                (local.set $c (call $read_byte))
                (br_if $eol (i32.lt_s (local.get $c) (i32.const 0)))
                (br_if $eol (i32.eq (local.get $c) (i32.const 10)))
                (br $comment)
              )
            )
            (global.set $line (i32.add (global.get $line) (i32.const 1)))
            (global.set $col (i32.const 1))
            (br $skip))
        )
      )
    )
  )

  ;; Read symbol
  (func $read_symbol (result i32)
    (local $start i32)
    (local $c i32)
    (local.set $start (global.get $input_pos))
    (block $done
      (loop $read
        (local.set $c (call $peek_byte))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))
        (br_if $done (i32.eqz (call $is_symbol_char (local.get $c))))
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (br $read)
      )
    )
    (call $copy_input_string (local.get $start) (global.get $input_pos))
  )

  ;; Read number
  (func $read_number (result i32)
    (local $value i32)
    (local $negative i32)
    (local $c i32)

    (local.set $value (i32.const 0))
    (local.set $negative (i32.const 0))

    (local.set $c (call $peek_byte))
    (if (i32.eq (local.get $c) (i32.const 45))
      (then
        (local.set $negative (i32.const 1))
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1))))
    )

    (block $done
      (loop $read
        (local.set $c (call $peek_byte))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))
        (br_if $done (i32.eqz (call $is_digit (local.get $c))))
        (local.set $value
          (i32.add
            (i32.mul (local.get $value) (i32.const 10))
            (i32.sub (local.get $c) (i32.const 48))))
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (br $read)
      )
    )

    (if (result i32) (local.get $negative)
      (then (i32.sub (i32.const 0) (local.get $value)))
      (else (local.get $value)))
  )

  ;; Read string
  (func $read_string (result i32)
    (local $start i32)
    (local $c i32)
    (local $len i32)
    (local $str i32)
    (local $i i32)
    (local $dst i32)

    ;; Skip opening quote
    (drop (call $read_byte))
    (global.set $col (i32.add (global.get $col) (i32.const 1)))
    (local.set $start (global.get $input_pos))
    (local.set $len (i32.const 0))

    ;; Find end and count length
    (block $done
      (loop $scan
        (local.set $c (call $peek_byte))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))
        (br_if $done (i32.eq (local.get $c) (i32.const 34)))

        (if (i32.eq (local.get $c) (i32.const 92))  ;; backslash
          (then
            (drop (call $read_byte))
            (drop (call $read_byte))
            (local.set $len (i32.add (local.get $len) (i32.const 1)))
            (global.set $col (i32.add (global.get $col) (i32.const 2)))
            (br $scan))
        )

        (drop (call $read_byte))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (br $scan)
      )
    )

    ;; Skip closing quote
    (drop (call $read_byte))
    (global.set $col (i32.add (global.get $col) (i32.const 1)))

    ;; Create string
    (local.set $str (call $make_string (local.get $len)))
    (local.set $dst (i32.add (local.get $str) (i32.const 4)))
    (local.set $i (i32.const 0))

    ;; Copy with escape handling
    (block $copy_done
      (loop $copy
        (br_if $copy_done (i32.ge_u (local.get $i) (local.get $len)))
        (local.set $c (i32.load8_u (i32.add (global.get $INPUT_START) (local.get $start))))
        (local.set $start (i32.add (local.get $start) (i32.const 1)))

        (if (i32.eq (local.get $c) (i32.const 92))
          (then
            (local.set $c (i32.load8_u (i32.add (global.get $INPUT_START) (local.get $start))))
            (local.set $start (i32.add (local.get $start) (i32.const 1)))
            (if (i32.eq (local.get $c) (i32.const 110))
              (then (local.set $c (i32.const 10))))
            (if (i32.eq (local.get $c) (i32.const 116))
              (then (local.set $c (i32.const 9)))))
        )

        (i32.store8 (local.get $dst) (local.get $c))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )

    (local.get $str)
  )

  ;; Get next token
  (func $next_token (export "next_token") (result i32)
    (local $c i32)

    (call $skip_ws)
    (local.set $c (call $peek_byte))

    (if (i32.lt_s (local.get $c) (i32.const 0))
      (then
        (global.set $token_type (global.get $TOK_EOF))
        (return (global.get $TOK_EOF)))
    )

    (if (i32.eq (local.get $c) (i32.const 40))
      (then
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (global.set $token_type (global.get $TOK_LPAREN))
        (return (global.get $TOK_LPAREN)))
    )

    (if (i32.eq (local.get $c) (i32.const 41))
      (then
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (global.set $token_type (global.get $TOK_RPAREN))
        (return (global.get $TOK_RPAREN)))
    )

    (if (i32.eq (local.get $c) (i32.const 91))
      (then
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (global.set $token_type (global.get $TOK_LBRACKET))
        (return (global.get $TOK_LBRACKET)))
    )

    (if (i32.eq (local.get $c) (i32.const 93))
      (then
        (drop (call $read_byte))
        (global.set $col (i32.add (global.get $col) (i32.const 1)))
        (global.set $token_type (global.get $TOK_RBRACKET))
        (return (global.get $TOK_RBRACKET)))
    )

    (if (i32.eq (local.get $c) (i32.const 34))
      (then
        (global.set $token_type (global.get $TOK_STRING))
        (global.set $token_value (call $read_string))
        (return (global.get $TOK_STRING)))
    )

    (if (i32.or
          (call $is_digit (local.get $c))
          (i32.and
            (i32.eq (local.get $c) (i32.const 45))
            (call $is_digit (call $peek_byte_ahead (i32.const 1)))))
      (then
        (global.set $token_type (global.get $TOK_NUMBER))
        (global.set $token_value (call $read_number))
        (return (global.get $TOK_NUMBER)))
    )

    (if (call $is_symbol_start (local.get $c))
      (then
        (global.set $token_type (global.get $TOK_SYMBOL))
        (global.set $token_value (call $read_symbol))
        (return (global.get $TOK_SYMBOL)))
    )

    ;; Unknown - skip
    (drop (call $read_byte))
    (call $next_token)
  )

  ;; ============================================================
  ;; Parser (embedded - simplified)
  ;; ============================================================

  (global $nil_node (mut i32) (i32.const 0))
  (global $current_token (mut i32) (i32.const 0))

  (func $nil (export "nil") (result i32)
    (global.get $nil_node)
  )

  ;; AST node constructors
  (func $alloc_cons (param $car i32) (param $cdr i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 12)))
    (i32.store (local.get $node) (global.get $AST_CONS))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $car))
    (i32.store (i32.add (local.get $node) (i32.const 8)) (local.get $cdr))
    (local.get $node)
  )

  (func $alloc_symbol (param $name i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 12)))
    (i32.store (local.get $node) (global.get $AST_SYMBOL))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (i32.const 0))
    (i32.store (i32.add (local.get $node) (i32.const 8)) (local.get $name))
    (local.get $node)
  )

  (func $alloc_number (param $value i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 8)))
    (i32.store (local.get $node) (global.get $AST_NUMBER))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $value))
    (local.get $node)
  )

  (func $alloc_string (param $str i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 8)))
    (i32.store (local.get $node) (global.get $AST_STRING))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $str))
    (local.get $node)
  )

  (func $alloc_vector (param $len i32) (param $data i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 12)))
    (i32.store (local.get $node) (global.get $AST_VECTOR))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $len))
    (i32.store (i32.add (local.get $node) (i32.const 8)) (local.get $data))
    (local.get $node)
  )

  ;; AST accessors
  (func $node_type (export "node_type") (param $node i32) (result i32)
    (i32.load (local.get $node))
  )

  (func $car (export "car") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  (func $cdr (export "cdr") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 8)))
  )

  (func $symbol_name (export "symbol_name_ast") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 8)))
  )

  (func $number_value (export "number_value") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  (func $vector_len (export "vector_len") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  (func $vector_data (export "vector_data") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 8)))
  )

  ;; Reverse list
  (func $reverse_list (param $list i32) (result i32)
    (local $prev i32)
    (local $current i32)
    (local $next i32)

    (local.set $prev (global.get $nil_node))
    (local.set $current (local.get $list))

    (block $done
      (loop $rev
        (br_if $done (i32.eq (call $node_type (local.get $current)) (global.get $AST_NIL)))
        (local.set $next (call $cdr (local.get $current)))
        (i32.store (i32.add (local.get $current) (i32.const 8)) (local.get $prev))
        (local.set $prev (local.get $current))
        (local.set $current (local.get $next))
        (br $rev)
      )
    )
    (local.get $prev)
  )

  ;; Read list
  (func $read_list (result i32)
    (local $head i32)
    (local $elem i32)

    (local.set $head (global.get $nil_node))

    (block $done
      (loop $elements
        (br_if $done (i32.eq (global.get $current_token) (global.get $TOK_RPAREN)))
        (br_if $done (i32.eq (global.get $current_token) (global.get $TOK_EOF)))

        (local.set $elem (call $read_form))
        (local.set $head (call $alloc_cons (local.get $elem) (local.get $head)))
        (br $elements)
      )
    )

    (global.set $current_token (call $next_token))
    (call $reverse_list (local.get $head))
  )

  ;; Read vector
  (func $read_vector (result i32)
    (local $list i32)
    (local $len i32)
    (local $data i32)
    (local $i i32)
    (local $current i32)

    (local.set $list (global.get $nil_node))
    (local.set $len (i32.const 0))

    (block $done
      (loop $elements
        (br_if $done (i32.eq (global.get $current_token) (global.get $TOK_RBRACKET)))
        (br_if $done (i32.eq (global.get $current_token) (global.get $TOK_EOF)))

        (local.set $list
          (call $alloc_cons (call $read_form) (local.get $list)))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))
        (br $elements)
      )
    )

    (global.set $current_token (call $next_token))
    (local.set $list (call $reverse_list (local.get $list)))

    ;; Convert to array
    (local.set $data (call $alloc (i32.mul (local.get $len) (i32.const 4))))
    (local.set $i (i32.const 0))
    (local.set $current (local.get $list))
    (block $copy_done
      (loop $copy
        (br_if $copy_done (i32.ge_u (local.get $i) (local.get $len)))
        (i32.store
          (i32.add (local.get $data) (i32.mul (local.get $i) (i32.const 4)))
          (call $car (local.get $current)))
        (local.set $current (call $cdr (local.get $current)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )

    (call $alloc_vector (local.get $len) (local.get $data))
  )

  ;; Read single form
  (func $read_form (result i32)
    (local $tok i32)
    (local $value i32)

    (local.set $tok (global.get $current_token))

    (if (i32.eq (local.get $tok) (global.get $TOK_LPAREN))
      (then
        (global.set $current_token (call $next_token))
        (return (call $read_list)))
    )

    (if (i32.eq (local.get $tok) (global.get $TOK_LBRACKET))
      (then
        (global.set $current_token (call $next_token))
        (return (call $read_vector)))
    )

    (if (i32.eq (local.get $tok) (global.get $TOK_NUMBER))
      (then
        (local.set $value (global.get $token_value))
        (global.set $current_token (call $next_token))
        (return (call $alloc_number (local.get $value))))
    )

    (if (i32.eq (local.get $tok) (global.get $TOK_STRING))
      (then
        (local.set $value (global.get $token_value))
        (global.set $current_token (call $next_token))
        (return (call $alloc_string (local.get $value))))
    )

    (if (i32.eq (local.get $tok) (global.get $TOK_SYMBOL))
      (then
        (local.set $value (global.get $token_value))
        (global.set $current_token (call $next_token))
        (return (call $alloc_symbol (local.get $value))))
    )

    (global.get $nil_node)
  )

  ;; Read all forms
  (func $read_all (result i32)
    (local $head i32)
    (local $tail i32)
    (local $form i32)
    (local $new_cell i32)

    (local.set $head (global.get $nil_node))
    (local.set $tail (global.get $nil_node))

    (block $done
      (loop $forms
        (br_if $done (i32.eq (global.get $current_token) (global.get $TOK_EOF)))

        (local.set $form (call $read_form))
        (local.set $new_cell (call $alloc_cons (local.get $form) (global.get $nil_node)))

        (if (i32.eq (call $node_type (local.get $head)) (global.get $AST_NIL))
          (then
            (local.set $head (local.get $new_cell))
            (local.set $tail (local.get $new_cell)))
          (else
            (i32.store (i32.add (local.get $tail) (i32.const 8)) (local.get $new_cell))
            (local.set $tail (local.get $new_cell)))
        )
        (br $forms)
      )
    )

    (local.get $head)
  )

  ;; ============================================================
  ;; Type Environment (embedded)
  ;; ============================================================

  (global $type_env (mut i32) (i32.const 0))

  (func $bind_type (export "bind_type") (param $name i32) (param $type i32)
    (local $entry i32)
    (local.set $entry (call $alloc (i32.const 12)))
    (i32.store (local.get $entry) (local.get $name))
    (i32.store (i32.add (local.get $entry) (i32.const 4)) (local.get $type))
    (i32.store (i32.add (local.get $entry) (i32.const 8)) (global.get $type_env))
    (global.set $type_env (local.get $entry))
  )

  (func $lookup_type (export "lookup_type") (param $name i32) (result i32)
    (local $entry i32)
    (local $entry_name i32)

    (local.set $entry (global.get $type_env))
    (block $not_found
      (loop $search
        (br_if $not_found (i32.eqz (local.get $entry)))
        (local.set $entry_name (i32.load (local.get $entry)))
        (if (call $string_eq (local.get $name) (local.get $entry_name))
          (then (return (i32.load (i32.add (local.get $entry) (i32.const 4)))))
        )
        (local.set $entry (i32.load (i32.add (local.get $entry) (i32.const 8))))
        (br $search)
      )
    )
    (i32.const -1)  ;; TYPE_ERROR
  )

  (func $clear_type_env (export "clear_env")
    (global.set $type_env (i32.const 0))
  )

  (func $parse_type (export "parse_type") (param $node i32) (result i32)
    (local $name i32)
    (local $sym_id i32)
    (local $len i32)
    (local $data i32)

    (if (i32.ne (call $node_type (local.get $node)) (global.get $AST_SYMBOL))
      (then (return (i32.const -1)))
    )

    (local.set $name (call $symbol_name (local.get $node)))
    (local.set $len (call $string_len (local.get $name)))
    (local.set $data (call $string_data (local.get $name)))

    ;; Check for i32
    (if (i32.eq (local.get $len) (i32.const 3))
      (then
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $data)) (i32.const 105))  ;; 'i'
              (i32.and
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 1))) (i32.const 51))   ;; '3'
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 2))) (i32.const 50)))) ;; '2'
          (then (return (global.get $TYPE_I32)))
        )
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $data)) (i32.const 105))  ;; 'i'
              (i32.and
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 1))) (i32.const 54))   ;; '6'
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 2))) (i32.const 52)))) ;; '4'
          (then (return (global.get $TYPE_I64)))
        )
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $data)) (i32.const 102)) ;; 'f'
              (i32.and
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 1))) (i32.const 51))   ;; '3'
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 2))) (i32.const 50)))) ;; '2'
          (then (return (global.get $TYPE_F32)))
        )
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $data)) (i32.const 102)) ;; 'f'
              (i32.and
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 1))) (i32.const 54))   ;; '6'
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 2))) (i32.const 52)))) ;; '4'
          (then (return (global.get $TYPE_F64)))
        )
        ;; Check for 'any'
        (if (i32.and
              (i32.eq (i32.load8_u (local.get $data)) (i32.const 97))  ;; 'a'
              (i32.and
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 1))) (i32.const 110)) ;; 'n'
                (i32.eq (i32.load8_u (i32.add (local.get $data) (i32.const 2))) (i32.const 121)))) ;; 'y'
          (then (return (global.get $TYPE_ANY)))
        )
      )
    )

    (i32.const -1)  ;; TYPE_ERROR
  )

  ;; ============================================================
  ;; Code Generator (embedded)
  ;; ============================================================

  (global $indent_level (mut i32) (i32.const 0))

  ;; Arithmetic symbol IDs (set during init)
  (global $SYM_ADD (mut i32) (i32.const 0))
  (global $SYM_SUB (mut i32) (i32.const 0))
  (global $SYM_MUL (mut i32) (i32.const 0))
  (global $SYM_DIV_OP (mut i32) (i32.const 0))
  (global $SYM_LT_OP (mut i32) (i32.const 0))
  (global $SYM_GT_OP (mut i32) (i32.const 0))
  (global $SYM_LE_OP (mut i32) (i32.const 0))
  (global $SYM_GE_OP (mut i32) (i32.const 0))
  (global $SYM_EQ_OP (mut i32) (i32.const 0))

  ;; Boxing symbol IDs (for any type)
  (global $SYM_BOX (mut i32) (i32.const 0))
  (global $SYM_UNBOX (mut i32) (i32.const 0))
  (global $SYM_TYPE_OF (mut i32) (i32.const 0))

  ;; Memory access symbol IDs (for self-hosted compiler)
  (global $SYM_MEM_LOAD8 (mut i32) (i32.const 0))
  (global $SYM_MEM_STORE8 (mut i32) (i32.const 0))
  (global $SYM_MEM_LOAD (mut i32) (i32.const 0))
  (global $SYM_MEM_STORE (mut i32) (i32.const 0))

  ;; Helper: write type name
  (func $emit_type (param $type i32)
    (if (i32.eq (local.get $type) (global.get $TYPE_I32))
      (then
        (call $write_byte (i32.const 105)) (call $write_byte (i32.const 51)) (call $write_byte (i32.const 50))
        (return)))
    (if (i32.eq (local.get $type) (global.get $TYPE_I64))
      (then
        (call $write_byte (i32.const 105)) (call $write_byte (i32.const 54)) (call $write_byte (i32.const 52))
        (return)))
    (if (i32.eq (local.get $type) (global.get $TYPE_F32))
      (then
        (call $write_byte (i32.const 102)) (call $write_byte (i32.const 51)) (call $write_byte (i32.const 50))
        (return)))
    (if (i32.eq (local.get $type) (global.get $TYPE_F64))
      (then
        (call $write_byte (i32.const 102)) (call $write_byte (i32.const 54)) (call $write_byte (i32.const 52))
        (return)))
    ;; TYPE_ANY is represented as i32 (pointer to boxed value)
    (if (i32.eq (local.get $type) (global.get $TYPE_ANY))
      (then
        (call $write_byte (i32.const 105)) (call $write_byte (i32.const 51)) (call $write_byte (i32.const 50))
        (return)))
    ;; Default to i32
    (call $write_byte (i32.const 105)) (call $write_byte (i32.const 51)) (call $write_byte (i32.const 50))
  )

  ;; Helper: write cantrip string
  (func $emit_str (param $str i32)
    (local $len i32)
    (local $data i32)
    (local $i i32)
    (local.set $len (call $string_len (local.get $str)))
    (local.set $data (call $string_data (local.get $str)))
    (local.set $i (i32.const 0))
    (block $done
      (loop $write
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (call $write_byte (i32.load8_u (i32.add (local.get $data) (local.get $i))))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $write)
      )
    )
  )

  ;; Forward declaration for mutual recursion
  (func $emit_expr (param $node i32) (result i32)
    (local $type i32)
    (local $head i32)
    (local $sym_id i32)
    (local $name_ptr i32)
    (local $arg1 i32)
    (local $arg2 i32)
    (local $arg1_type i32)

    (local.set $type (call $node_type (local.get $node)))

    ;; NUMBER
    (if (i32.eq (local.get $type) (global.get $AST_NUMBER))
      (then
        (call $write_byte (i32.const 40))  ;; '('
        (call $emit_type (global.get $TYPE_I32))
        (call $write_byte (i32.const 46))  ;; '.'
        (call $write_byte (i32.const 99))  ;; 'c'
        (call $write_byte (i32.const 111)) ;; 'o'
        (call $write_byte (i32.const 110)) ;; 'n'
        (call $write_byte (i32.const 115)) ;; 's'
        (call $write_byte (i32.const 116)) ;; 't'
        (call $write_byte (i32.const 32))  ;; ' '
        (call $write_i32 (call $number_value (local.get $node)))
        (call $write_byte (i32.const 41))  ;; ')'
        (return (global.get $TYPE_I32)))
    )

    ;; SYMBOL - local.get
    (if (i32.eq (local.get $type) (global.get $AST_SYMBOL))
      (then
        (local.set $name_ptr (call $symbol_name (local.get $node)))
        (call $write_byte (i32.const 40))  ;; '('
        (call $write_byte (i32.const 108)) ;; 'l'
        (call $write_byte (i32.const 111)) ;; 'o'
        (call $write_byte (i32.const 99))  ;; 'c'
        (call $write_byte (i32.const 97))  ;; 'a'
        (call $write_byte (i32.const 108)) ;; 'l'
        (call $write_byte (i32.const 46))  ;; '.'
        (call $write_byte (i32.const 103)) ;; 'g'
        (call $write_byte (i32.const 101)) ;; 'e'
        (call $write_byte (i32.const 116)) ;; 't'
        (call $write_byte (i32.const 32))  ;; ' '
        (call $write_byte (i32.const 36))  ;; '$'
        (call $emit_str (local.get $name_ptr))
        (call $write_byte (i32.const 41))  ;; ')'
        (return (call $lookup_type (local.get $name_ptr))))
    )

    ;; CONS - function call or special form
    (if (i32.eq (local.get $type) (global.get $AST_CONS))
      (then
        (local.set $head (call $car (local.get $node)))

        (if (i32.eq (call $node_type (local.get $head)) (global.get $AST_SYMBOL))
          (then
            (local.set $name_ptr (call $symbol_name (local.get $head)))
            (local.set $sym_id (call $intern_symbol (local.get $name_ptr)))

            ;; Check for 'if'
            (if (i32.eq (local.get $sym_id) (global.get $SYM_IF))
              (then (return (call $emit_if (local.get $node))))
            )

            ;; Check for 'let'
            (if (i32.eq (local.get $sym_id) (global.get $SYM_LET))
              (then (return (call $emit_let (local.get $node))))
            )

            ;; Check for 'do'
            (if (i32.eq (local.get $sym_id) (global.get $SYM_DO))
              (then (return (call $emit_do (local.get $node))))
            )

            ;; Check for arithmetic ops
            (if (i32.eq (local.get $sym_id) (global.get $SYM_ADD))
              (then (return (call $emit_binop (local.get $node) (i32.const 0))))  ;; add
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_SUB))
              (then (return (call $emit_binop (local.get $node) (i32.const 1))))  ;; sub
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_MUL))
              (then (return (call $emit_binop (local.get $node) (i32.const 2))))  ;; mul
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_DIV_OP))
              (then (return (call $emit_binop (local.get $node) (i32.const 3))))  ;; div
            )

            ;; Check for comparison ops
            (if (i32.eq (local.get $sym_id) (global.get $SYM_LT_OP))
              (then (return (call $emit_cmp (local.get $node) (i32.const 0))))  ;; lt
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_GT_OP))
              (then (return (call $emit_cmp (local.get $node) (i32.const 1))))  ;; gt
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_LE_OP))
              (then (return (call $emit_cmp (local.get $node) (i32.const 2))))  ;; le
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_GE_OP))
              (then (return (call $emit_cmp (local.get $node) (i32.const 3))))  ;; ge
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_EQ_OP))
              (then (return (call $emit_cmp (local.get $node) (i32.const 4))))  ;; eq
            )

            ;; Check for boxing operations
            (if (i32.eq (local.get $sym_id) (global.get $SYM_BOX))
              (then (return (call $emit_box (local.get $node))))
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_UNBOX))
              (then (return (call $emit_unbox (local.get $node))))
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_TYPE_OF))
              (then (return (call $emit_type_of (local.get $node))))
            )

            ;; Check for memory operations
            (if (i32.eq (local.get $sym_id) (global.get $SYM_MEM_LOAD8))
              (then (return (call $emit_mem_load8 (local.get $node))))
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_MEM_STORE8))
              (then (return (call $emit_mem_store8 (local.get $node))))
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_MEM_LOAD))
              (then (return (call $emit_mem_load (local.get $node))))
            )
            (if (i32.eq (local.get $sym_id) (global.get $SYM_MEM_STORE))
              (then (return (call $emit_mem_store (local.get $node))))
            )

            ;; Function call
            (call $write_byte (i32.const 40))  ;; '('
            (call $write_byte (i32.const 99))  ;; 'c'
            (call $write_byte (i32.const 97))  ;; 'a'
            (call $write_byte (i32.const 108)) ;; 'l'
            (call $write_byte (i32.const 108)) ;; 'l'
            (call $write_byte (i32.const 32))  ;; ' '
            (call $write_byte (i32.const 36))  ;; '$'
            (call $emit_str (local.get $name_ptr))
            (call $emit_args (call $cdr (local.get $node)))
            (call $write_byte (i32.const 41))  ;; ')'
            (return (global.get $TYPE_I32))
          )
        )
      )
    )

    ;; Default
    (global.get $TYPE_I32)
  )

  ;; Emit function arguments
  (func $emit_args (param $args i32)
    (block $done
      (loop $emit
        (br_if $done (i32.eq (call $node_type (local.get $args)) (global.get $AST_NIL)))
        (call $write_byte (i32.const 32))  ;; ' '
        (drop (call $emit_expr (call $car (local.get $args))))
        (local.set $args (call $cdr (local.get $args)))
        (br $emit)
      )
    )
  )

  ;; Emit binary operation
  (func $emit_binop (param $node i32) (param $op i32) (result i32)
    (local $arg1 i32)
    (local $arg2 i32)

    (local.set $arg1 (call $car (call $cdr (local.get $node))))
    (local.set $arg2 (call $car (call $cdr (call $cdr (local.get $node)))))

    (call $write_byte (i32.const 40))  ;; '('
    (call $emit_type (global.get $TYPE_I32))
    (call $write_byte (i32.const 46))  ;; '.'

    ;; Operation name
    (if (i32.eq (local.get $op) (i32.const 0))
      (then (call $write_byte (i32.const 97)) (call $write_byte (i32.const 100)) (call $write_byte (i32.const 100))))  ;; add
    (if (i32.eq (local.get $op) (i32.const 1))
      (then (call $write_byte (i32.const 115)) (call $write_byte (i32.const 117)) (call $write_byte (i32.const 98))))  ;; sub
    (if (i32.eq (local.get $op) (i32.const 2))
      (then (call $write_byte (i32.const 109)) (call $write_byte (i32.const 117)) (call $write_byte (i32.const 108))))  ;; mul
    (if (i32.eq (local.get $op) (i32.const 3))
      (then (call $write_byte (i32.const 100)) (call $write_byte (i32.const 105)) (call $write_byte (i32.const 118))    ;; div_s
            (call $write_byte (i32.const 95)) (call $write_byte (i32.const 115))))

    (call $write_byte (i32.const 32))  ;; ' '
    (drop (call $emit_expr (local.get $arg1)))
    (call $write_byte (i32.const 32))  ;; ' '
    (drop (call $emit_expr (local.get $arg2)))
    (call $write_byte (i32.const 41))  ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit comparison operation
  (func $emit_cmp (param $node i32) (param $op i32) (result i32)
    (local $arg1 i32)
    (local $arg2 i32)

    (local.set $arg1 (call $car (call $cdr (local.get $node))))
    (local.set $arg2 (call $car (call $cdr (call $cdr (local.get $node)))))

    (call $write_byte (i32.const 40))  ;; '('
    (call $emit_type (global.get $TYPE_I32))
    (call $write_byte (i32.const 46))  ;; '.'

    ;; Comparison name
    (if (i32.eq (local.get $op) (i32.const 0))
      (then (call $write_byte (i32.const 108)) (call $write_byte (i32.const 116))    ;; lt_s
            (call $write_byte (i32.const 95)) (call $write_byte (i32.const 115))))
    (if (i32.eq (local.get $op) (i32.const 1))
      (then (call $write_byte (i32.const 103)) (call $write_byte (i32.const 116))    ;; gt_s
            (call $write_byte (i32.const 95)) (call $write_byte (i32.const 115))))
    (if (i32.eq (local.get $op) (i32.const 2))
      (then (call $write_byte (i32.const 108)) (call $write_byte (i32.const 101))    ;; le_s
            (call $write_byte (i32.const 95)) (call $write_byte (i32.const 115))))
    (if (i32.eq (local.get $op) (i32.const 3))
      (then (call $write_byte (i32.const 103)) (call $write_byte (i32.const 101))    ;; ge_s
            (call $write_byte (i32.const 95)) (call $write_byte (i32.const 115))))
    (if (i32.eq (local.get $op) (i32.const 4))
      (then (call $write_byte (i32.const 101)) (call $write_byte (i32.const 113))))  ;; eq

    (call $write_byte (i32.const 32))  ;; ' '
    (drop (call $emit_expr (local.get $arg1)))
    (call $write_byte (i32.const 32))  ;; ' '
    (drop (call $emit_expr (local.get $arg2)))
    (call $write_byte (i32.const 41))  ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit box expression: (box expr) -> (call $box_i32 expr)
  ;; Generates a call to the runtime box function
  (func $emit_box (param $node i32) (result i32)
    (local $arg i32)
    (local $arg_type i32)

    (local.set $arg (call $car (call $cdr (local.get $node))))

    ;; (call $box_i32 <expr>)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_byte (i32.const 98))   ;; 'b'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 120))  ;; 'x'
    (call $write_byte (i32.const 95))   ;; '_'
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 32))   ;; ' '
    (local.set $arg_type (call $emit_expr (local.get $arg)))
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_ANY)
  )

  ;; Emit unbox expression: (unbox expr) -> (call $unbox_i32 expr)
  ;; Generates a call to the runtime unbox function
  (func $emit_unbox (param $node i32) (result i32)
    (local $arg i32)

    (local.set $arg (call $car (call $cdr (local.get $node))))

    ;; (call $unbox_i32 <expr>)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 98))   ;; 'b'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 120))  ;; 'x'
    (call $write_byte (i32.const 95))   ;; '_'
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $arg)))
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit type-of expression: (type-of expr) -> (call $type_of expr)
  ;; Generates a call to the runtime type_of function
  (func $emit_type_of (param $node i32) (result i32)
    (local $arg i32)

    (local.set $arg (call $car (call $cdr (local.get $node))))

    ;; (call $type_of <expr>)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 121))  ;; 'y'
    (call $write_byte (i32.const 112))  ;; 'p'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 95))   ;; '_'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $arg)))
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit memory load byte: (@8 addr) -> (i32.load8_u addr)
  (func $emit_mem_load8 (param $node i32) (result i32)
    (local $addr i32)
    (local.set $addr (call $car (call $cdr (local.get $node))))

    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 100))  ;; 'd'
    (call $write_byte (i32.const 56))   ;; '8'
    (call $write_byte (i32.const 95))   ;; '_'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $addr)))
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit memory store byte: (st8 addr val) -> (block (result i32) (i32.store8 addr val) (i32.const 0))
  (func $emit_mem_store8 (param $node i32) (result i32)
    (local $addr i32)
    (local $val i32)
    (local.set $addr (call $car (call $cdr (local.get $node))))
    (local.set $val (call $car (call $cdr (call $cdr (local.get $node)))))

    ;; (block (result i32)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 98))   ;; 'b'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 107))  ;; 'k'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '

    ;; (i32.store8 addr val)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 56))   ;; '8'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $addr)))
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $val)))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '

    ;; (i32.const 0))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 48))   ;; '0'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit memory load i32: (@ addr) -> (i32.load addr)
  (func $emit_mem_load (param $node i32) (result i32)
    (local $addr i32)
    (local.set $addr (call $car (call $cdr (local.get $node))))

    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 97))   ;; 'a'
    (call $write_byte (i32.const 100))  ;; 'd'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $addr)))
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit memory store i32: (st addr val) -> (block (result i32) (i32.store addr val) (i32.const 0))
  (func $emit_mem_store (param $node i32) (result i32)
    (local $addr i32)
    (local $val i32)
    (local.set $addr (call $car (call $cdr (local.get $node))))
    (local.set $val (call $car (call $cdr (call $cdr (local.get $node)))))

    ;; (block (result i32)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 98))   ;; 'b'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 107))  ;; 'k'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '

    ;; (i32.store addr val)
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $addr)))
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $val)))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '

    ;; (i32.const 0))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 51))   ;; '3'
    (call $write_byte (i32.const 50))   ;; '2'
    (call $write_byte (i32.const 46))   ;; '.'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 48))   ;; '0'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit if expression
  (func $emit_if (param $node i32) (result i32)
    (local $cond i32)
    (local $then_branch i32)
    (local $else_branch i32)

    (local.set $cond (call $car (call $cdr (local.get $node))))
    (local.set $then_branch (call $car (call $cdr (call $cdr (local.get $node)))))
    (local.set $else_branch (call $car (call $cdr (call $cdr (call $cdr (local.get $node))))))

    ;; (if (result i32) cond (then ...) (else ...))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 105))  ;; 'i'
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $emit_type (global.get $TYPE_I32))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $cond)))
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 104))  ;; 'h'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $then_branch)))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 32))   ;; ' '
    (drop (call $emit_expr (local.get $else_branch)))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 41))   ;; ')'

    (global.get $TYPE_I32)
  )

  ;; Emit let expression
  (func $emit_let (param $node i32) (result i32)
    (local $bindings i32)
    (local $body i32)
    (local $data i32)
    (local $len i32)
    (local $i i32)
    (local $var_name i32)
    (local $var_value i32)
    (local $var_type i32)

    (local.set $bindings (call $car (call $cdr (local.get $node))))
    (local.set $body (call $car (call $cdr (call $cdr (local.get $node)))))

    (if (i32.ne (call $node_type (local.get $bindings)) (global.get $AST_VECTOR))
      (then (return (global.get $TYPE_I32)))
    )

    (local.set $data (call $vector_data (local.get $bindings)))
    (local.set $len (call $vector_len (local.get $bindings)))
    (local.set $i (i32.const 0))

    ;; Emit local.set for each binding
    (block $done
      (loop $bind
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))
        (br_if $done (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $len)))

        (local.set $var_name
          (i32.load (i32.add (local.get $data) (i32.mul (local.get $i) (i32.const 4)))))
        (local.set $var_value
          (i32.load (i32.add (local.get $data) (i32.mul (i32.add (local.get $i) (i32.const 1)) (i32.const 4)))))

        ;; (local.set $name value)
        (call $write_byte (i32.const 40))  ;; '('
        (call $write_byte (i32.const 108)) ;; 'l'
        (call $write_byte (i32.const 111)) ;; 'o'
        (call $write_byte (i32.const 99))  ;; 'c'
        (call $write_byte (i32.const 97))  ;; 'a'
        (call $write_byte (i32.const 108)) ;; 'l'
        (call $write_byte (i32.const 46))  ;; '.'
        (call $write_byte (i32.const 115)) ;; 's'
        (call $write_byte (i32.const 101)) ;; 'e'
        (call $write_byte (i32.const 116)) ;; 't'
        (call $write_byte (i32.const 32))  ;; ' '
        (call $write_byte (i32.const 36))  ;; '$'
        (call $emit_str (call $symbol_name (local.get $var_name)))
        (call $write_byte (i32.const 32))  ;; ' '
        (local.set $var_type (call $emit_expr (local.get $var_value)))
        (call $write_byte (i32.const 41))  ;; ')'
        (call $write_byte (i32.const 32))  ;; ' '

        ;; Bind in type env
        (call $bind_type
          (call $symbol_name (local.get $var_name))
          (local.get $var_type))

        (local.set $i (i32.add (local.get $i) (i32.const 2)))
        (br $bind)
      )
    )

    ;; Emit body
    (call $emit_expr (local.get $body))
  )

  ;; Emit do block: (do expr1 expr2 ... exprN)
  ;; Evaluates all expressions, returns value of last
  (func $emit_do (param $node i32) (result i32)
    (local $exprs i32)
    (local $current i32)
    (local $next i32)
    (local $result_type i32)

    ;; Get list of expressions (skip 'do' symbol)
    (local.set $exprs (call $cdr (local.get $node)))
    (local.set $result_type (global.get $TYPE_I32))

    ;; Handle empty do block
    (if (i32.eq (local.get $exprs) (global.get $nil_node))
      (then
        ;; Return nil/0
        (call $write_byte (i32.const 40))  ;; '('
        (call $write_byte (i32.const 105)) ;; 'i'
        (call $write_byte (i32.const 51))  ;; '3'
        (call $write_byte (i32.const 50))  ;; '2'
        (call $write_byte (i32.const 46))  ;; '.'
        (call $write_byte (i32.const 99))  ;; 'c'
        (call $write_byte (i32.const 111)) ;; 'o'
        (call $write_byte (i32.const 110)) ;; 'n'
        (call $write_byte (i32.const 115)) ;; 's'
        (call $write_byte (i32.const 116)) ;; 't'
        (call $write_byte (i32.const 32))  ;; ' '
        (call $write_byte (i32.const 48))  ;; '0'
        (call $write_byte (i32.const 41))  ;; ')'
        (return (global.get $TYPE_I32))
      )
    )

    ;; Walk expressions
    (local.set $current (local.get $exprs))
    (block $done
      (loop $emit
        (br_if $done (i32.eq (local.get $current) (global.get $nil_node)))

        (local.set $next (call $cdr (local.get $current)))

        (if (i32.eq (local.get $next) (global.get $nil_node))
          (then
            ;; Last expression - emit without drop, capture type
            (local.set $result_type (call $emit_expr (call $car (local.get $current))))
          )
          (else
            ;; Not last - wrap in drop
            (call $write_byte (i32.const 40))  ;; '('
            (call $write_byte (i32.const 100)) ;; 'd'
            (call $write_byte (i32.const 114)) ;; 'r'
            (call $write_byte (i32.const 111)) ;; 'o'
            (call $write_byte (i32.const 112)) ;; 'p'
            (call $write_byte (i32.const 32))  ;; ' '
            (drop (call $emit_expr (call $car (local.get $current))))
            (call $write_byte (i32.const 41))  ;; ')'
            (call $write_byte (i32.const 32))  ;; ' '
          )
        )

        (local.set $current (local.get $next))
        (br $emit)
      )
    )

    (local.get $result_type)
  )

  ;; Emit function definition
  (func $emit_defn (param $node i32)
    (local $name i32)
    (local $params i32)
    (local $body i32)
    (local $result_type i32)
    (local $data i32)
    (local $len i32)
    (local $i i32)
    (local $param_name i32)
    (local $param_type i32)

    ;; Clear type environment
    (call $clear_type_env)

    ;; (defn name [params] body)
    (local.set $name (call $car (call $cdr (local.get $node))))
    (local.set $params (call $car (call $cdr (call $cdr (local.get $node)))))
    (local.set $body (call $car (call $cdr (call $cdr (call $cdr (local.get $node))))))

    ;; Default result type
    (local.set $result_type (global.get $TYPE_I32))

    ;; Emit function header
    (call $write_indent (global.get $indent_level))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $emit_str (call $symbol_name (local.get $name)))

    ;; Emit parameters
    (if (i32.eq (call $node_type (local.get $params)) (global.get $AST_VECTOR))
      (then
        (local.set $data (call $vector_data (local.get $params)))
        (local.set $len (call $vector_len (local.get $params)))
        (local.set $i (i32.const 0))

        (block $params_done
          (loop $emit_param
            (br_if $params_done (i32.ge_u (local.get $i) (local.get $len)))
            (br_if $params_done (i32.ge_u (i32.add (local.get $i) (i32.const 1)) (local.get $len)))

            (local.set $param_name
              (i32.load (i32.add (local.get $data) (i32.mul (local.get $i) (i32.const 4)))))
            (local.set $param_type
              (i32.load (i32.add (local.get $data) (i32.mul (i32.add (local.get $i) (i32.const 1)) (i32.const 4)))))

            ;; (param $name type)
            (call $write_byte (i32.const 32))   ;; ' '
            (call $write_byte (i32.const 40))   ;; '('
            (call $write_byte (i32.const 112))  ;; 'p'
            (call $write_byte (i32.const 97))   ;; 'a'
            (call $write_byte (i32.const 114))  ;; 'r'
            (call $write_byte (i32.const 97))   ;; 'a'
            (call $write_byte (i32.const 109))  ;; 'm'
            (call $write_byte (i32.const 32))   ;; ' '
            (call $write_byte (i32.const 36))   ;; '$'
            (call $emit_str (call $symbol_name (local.get $param_name)))
            (call $write_byte (i32.const 32))   ;; ' '
            (call $emit_type (call $parse_type (local.get $param_type)))
            (call $write_byte (i32.const 41))   ;; ')'

            ;; Bind parameter type
            (call $bind_type
              (call $symbol_name (local.get $param_name))
              (call $parse_type (local.get $param_type)))

            (local.set $i (i32.add (local.get $i) (i32.const 2)))
            (br $emit_param)
          )
        )
      )
    )

    ;; Result type
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 115))  ;; 's'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $emit_type (local.get $result_type))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)

    ;; Emit locals for let bindings (scan body for let forms)
    (call $emit_let_locals (local.get $body))

    ;; Emit body
    (global.set $indent_level (i32.add (global.get $indent_level) (i32.const 1)))
    (call $write_indent (global.get $indent_level))
    (drop (call $emit_expr (local.get $body)))
    (call $write_byte (i32.const 41))   ;; ')' close func
    (call $write_newline)
    (global.set $indent_level (i32.sub (global.get $indent_level) (i32.const 1)))
    (call $write_newline)
  )

  ;; Emit local declarations for let bindings (walks entire AST)
  (func $emit_let_locals (param $node i32)
    (local $type i32)
    (local $bindings i32)
    (local $data i32)
    (local $len i32)
    (local $i i32)
    (local $var_name i32)
    (local $head_sym i32)
    (local $current i32)

    (local.set $type (call $node_type (local.get $node)))

    ;; Only process cons cells (lists)
    (if (i32.eq (local.get $type) (global.get $AST_CONS))
      (then
        ;; Check if head is a symbol
        (if (i32.eq (call $node_type (call $car (local.get $node))) (global.get $AST_SYMBOL))
          (then
            (local.set $head_sym (call $intern_symbol (call $symbol_name (call $car (local.get $node)))))

            ;; Check for let form
            (if (i32.eq (local.get $head_sym) (global.get $SYM_LET))
              (then
                ;; Found a let - emit locals
                (local.set $bindings (call $car (call $cdr (local.get $node))))
                (if (i32.eq (call $node_type (local.get $bindings)) (global.get $AST_VECTOR))
                  (then
                    (local.set $data (call $vector_data (local.get $bindings)))
                    (local.set $len (call $vector_len (local.get $bindings)))
                    (local.set $i (i32.const 0))

                    (block $done
                      (loop $emit
                        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))

                        (local.set $var_name
                          (i32.load (i32.add (local.get $data) (i32.mul (local.get $i) (i32.const 4)))))

                        (if (i32.eq (call $node_type (local.get $var_name)) (global.get $AST_SYMBOL))
                          (then
                            (global.set $indent_level (i32.add (global.get $indent_level) (i32.const 1)))
                            (call $write_indent (global.get $indent_level))
                            (call $write_byte (i32.const 40))  ;; '('
                            (call $write_byte (i32.const 108)) ;; 'l'
                            (call $write_byte (i32.const 111)) ;; 'o'
                            (call $write_byte (i32.const 99))  ;; 'c'
                            (call $write_byte (i32.const 97))  ;; 'a'
                            (call $write_byte (i32.const 108)) ;; 'l'
                            (call $write_byte (i32.const 32))  ;; ' '
                            (call $write_byte (i32.const 36))  ;; '$'
                            (call $emit_str (call $symbol_name (local.get $var_name)))
                            (call $write_byte (i32.const 32))  ;; ' '
                            (call $emit_type (global.get $TYPE_I32))
                            (call $write_byte (i32.const 41))  ;; ')'
                            (call $write_newline)
                            (global.set $indent_level (i32.sub (global.get $indent_level) (i32.const 1)))
                          )
                        )

                        ;; Also recurse into binding values to find nested lets
                        (if (i32.lt_u (i32.add (local.get $i) (i32.const 1)) (local.get $len))
                          (then
                            (call $emit_let_locals
                              (i32.load (i32.add (local.get $data) (i32.mul (i32.add (local.get $i) (i32.const 1)) (i32.const 4)))))
                          )
                        )

                        (local.set $i (i32.add (local.get $i) (i32.const 2)))
                        (br $emit)
                      )
                    )
                  )
                )
                ;; Recurse into let body
                (call $emit_let_locals (call $car (call $cdr (call $cdr (local.get $node)))))
              )
              (else
                ;; Not a let - recurse into all arguments
                (local.set $current (call $cdr (local.get $node)))
                (block $done_args
                  (loop $scan_args
                    (br_if $done_args (i32.eq (call $node_type (local.get $current)) (global.get $AST_NIL)))
                    (call $emit_let_locals (call $car (local.get $current)))
                    (local.set $current (call $cdr (local.get $current)))
                    (br $scan_args)
                  )
                )
              )
            )
          )
          (else
            ;; Head is not a symbol - recurse into all elements
            (local.set $current (local.get $node))
            (block $done_list
              (loop $scan_list
                (br_if $done_list (i32.eq (call $node_type (local.get $current)) (global.get $AST_NIL)))
                (call $emit_let_locals (call $car (local.get $current)))
                (local.set $current (call $cdr (local.get $current)))
                (br $scan_list)
              )
            )
          )
        )
      )
    )
  )

  ;; Emit export
  (func $emit_export (param $name i32)
    (call $write_indent (global.get $indent_level))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 120))  ;; 'x'
    (call $write_byte (i32.const 112))  ;; 'p'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 34))   ;; '"'
    (call $emit_str (local.get $name))
    (call $write_byte (i32.const 34))   ;; '"'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 102))  ;; 'f'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 110))  ;; 'n'
    (call $write_byte (i32.const 99))   ;; 'c'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 36))   ;; '$'
    (call $emit_str (local.get $name))
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)
  )

  ;; ============================================================
  ;; Main Compile Function (T043)
  ;; ============================================================

  ;; Main entry point
  ;; Input: source code length (source in memory at 0x0000)
  ;; Output: WAT length (WAT in memory at 0x1000), or 0 on error
  (func $compile (export "compile") (param $input_len i32) (result i32)
    (local $forms i32)
    (local $form i32)
    (local $head i32)
    (local $exports i32)

    ;; Initialize
    (call $heap_reset)
    (call $reset_output)
    (call $clear_type_env)
    (global.set $error_code (i32.const 0))
    (global.set $input_pos (i32.const 0))
    (global.set $input_len (local.get $input_len))
    (global.set $line (i32.const 1))
    (global.set $col (i32.const 1))
    (global.set $indent_level (i32.const 0))

    ;; Initialize nil node
    (global.set $nil_node (call $alloc (i32.const 4)))
    (i32.store (global.get $nil_node) (global.get $AST_NIL))

    ;; Initialize symbol table
    (call $init_symbols)

    ;; Initialize operator symbols
    (global.set $SYM_ADD
      (call $intern_symbol (call $make_keyword
        (i32.const 43) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))
    (global.set $SYM_SUB
      (call $intern_symbol (call $make_keyword
        (i32.const 45) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))
    (global.set $SYM_MUL
      (call $intern_symbol (call $make_keyword
        (i32.const 42) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))
    (global.set $SYM_DIV_OP
      (call $intern_symbol (call $make_keyword
        (i32.const 47) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))
    (global.set $SYM_LT_OP
      (call $intern_symbol (call $make_keyword
        (i32.const 60) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))
    (global.set $SYM_GT_OP
      (call $intern_symbol (call $make_keyword
        (i32.const 62) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))
    (global.set $SYM_LE_OP
      (call $intern_symbol (call $make_keyword
        (i32.const 60) (i32.const 61) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))
    (global.set $SYM_GE_OP
      (call $intern_symbol (call $make_keyword
        (i32.const 62) (i32.const 61) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))
    (global.set $SYM_EQ_OP
      (call $intern_symbol (call $make_keyword
        (i32.const 61) (i32.const 0) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 1))))

    ;; Initialize boxing symbols
    ;; "box" = b(98), o(111), x(120)
    (global.set $SYM_BOX
      (call $intern_symbol (call $make_keyword
        (i32.const 98) (i32.const 111) (i32.const 120) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))
    ;; "unbox" = u(117), n(110), b(98), o(111), x(120)
    (global.set $SYM_UNBOX
      (call $intern_symbol (call $make_keyword
        (i32.const 117) (i32.const 110) (i32.const 98) (i32.const 111)
        (i32.const 120) (i32.const 0) (i32.const 0) (i32.const 5))))
    ;; "type-of" = t(116), y(121), p(112), e(101), -(45), o(111), f(102)
    (global.set $SYM_TYPE_OF
      (call $intern_symbol (call $make_keyword
        (i32.const 116) (i32.const 121) (i32.const 112) (i32.const 101)
        (i32.const 45) (i32.const 111) (i32.const 102) (i32.const 7))))

    ;; Initialize memory access symbols
    ;; "ld8" = l(108), d(100), 8(56) - load byte
    (global.set $SYM_MEM_LOAD8
      (call $intern_symbol (call $make_keyword
        (i32.const 108) (i32.const 100) (i32.const 56) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))
    ;; "st8" = s(115), t(116), 8(56) - store byte
    (global.set $SYM_MEM_STORE8
      (call $intern_symbol (call $make_keyword
        (i32.const 115) (i32.const 116) (i32.const 56) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 3))))
    ;; "ld" = l(108), d(100) - load i32
    (global.set $SYM_MEM_LOAD
      (call $intern_symbol (call $make_keyword
        (i32.const 108) (i32.const 100) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))
    ;; "st" = s(115), t(116) - store i32
    (global.set $SYM_MEM_STORE
      (call $intern_symbol (call $make_keyword
        (i32.const 115) (i32.const 116) (i32.const 0) (i32.const 0)
        (i32.const 0) (i32.const 0) (i32.const 0) (i32.const 2))))

    ;; Parse input
    (global.set $current_token (call $next_token))
    (local.set $forms (call $read_all))

    ;; Emit module header
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 109))  ;; 'm'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 100))  ;; 'd'
    (call $write_byte (i32.const 117))  ;; 'u'
    (call $write_byte (i32.const 108))  ;; 'l'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_newline)
    (global.set $indent_level (i32.const 1))

    ;; Emit memory declaration: (memory (export "memory") 1)
    (call $write_indent (global.get $indent_level))
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 109))  ;; 'm'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 109))  ;; 'm'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 121))  ;; 'y'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 40))   ;; '('
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 120))  ;; 'x'
    (call $write_byte (i32.const 112))  ;; 'p'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 116))  ;; 't'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 34))   ;; '"'
    (call $write_byte (i32.const 109))  ;; 'm'
    (call $write_byte (i32.const 101))  ;; 'e'
    (call $write_byte (i32.const 109))  ;; 'm'
    (call $write_byte (i32.const 111))  ;; 'o'
    (call $write_byte (i32.const 114))  ;; 'r'
    (call $write_byte (i32.const 121))  ;; 'y'
    (call $write_byte (i32.const 34))   ;; '"'
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_byte (i32.const 32))   ;; ' '
    (call $write_byte (i32.const 56))   ;; '8' (8 pages = 512KB)
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)

    ;; Track exports
    (local.set $exports (global.get $nil_node))

    ;; Process each form
    (local.set $form (local.get $forms))
    (block $done
      (loop $process
        (br_if $done (i32.eq (call $node_type (local.get $form)) (global.get $AST_NIL)))

        (local.set $head (call $car (local.get $form)))

        ;; Check if it's a defn
        (if (i32.eq (call $node_type (local.get $head)) (global.get $AST_CONS))
          (then
            (if (i32.eq (call $node_type (call $car (local.get $head))) (global.get $AST_SYMBOL))
              (then
                (if (i32.eq (call $intern_symbol (call $symbol_name (call $car (local.get $head)))) (global.get $SYM_DEFN))
                  (then
                    ;; Emit function
                    (call $emit_defn (local.get $head))
                    ;; Track for export
                    (local.set $exports
                      (call $alloc_cons
                        (call $symbol_name (call $car (call $cdr (local.get $head))))
                        (local.get $exports)))
                  )
                )
              )
            )
          )
        )

        (local.set $form (call $cdr (local.get $form)))
        (br $process)
      )
    )

    ;; Emit exports
    (local.set $form (local.get $exports))
    (block $exports_done
      (loop $emit_exports
        (br_if $exports_done (i32.eq (call $node_type (local.get $form)) (global.get $AST_NIL)))
        (call $emit_export (call $car (local.get $form)))
        (local.set $form (call $cdr (local.get $form)))
        (br $emit_exports)
      )
    )

    ;; Close module
    (call $write_byte (i32.const 41))   ;; ')'
    (call $write_newline)

    ;; Return output length
    (call $get_output_len)
  )

  ;; ============================================================
  ;; Error Handling (T044)
  ;; ============================================================

  ;; Get error information
  (func $get_error (export "get_error") (result i32 i32)
    ;; Returns (offset, length) of error message in memory
    ;; For now, just return the error code location
    (global.get $error_code)
    (i32.const 4)
  )

  (func $get_error_line (export "get_error_line") (result i32)
    (global.get $error_line)
  )

  (func $get_error_col (export "get_error_col") (result i32)
    (global.get $error_col)
  )
)

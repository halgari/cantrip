;; parser.wat - S-expression parser for Cantrip bootstrap compiler
;;
;; AST Node Types (T016):
;;   0: NIL       empty list / null
;;   1: CONS      cons cell (car, cdr)
;;   2: SYMBOL    interned symbol
;;   3: NUMBER    i32 literal
;;   4: STRING    string literal
;;   5: VECTOR    [a b c] vector
;;
;; Node Memory Layout:
;;   All nodes: [i32 type][...fields]
;;
;;   CONS:   [type=1][i32 car][i32 cdr]             (12 bytes)
;;   SYMBOL: [type=2][i32 id][i32 name_ptr]         (12 bytes)
;;   NUMBER: [type=3][i32 value]                    (8 bytes)
;;   STRING: [type=4][i32 str_ptr]                  (8 bytes)
;;   VECTOR: [type=5][i32 len][i32 data_ptr]        (12 bytes)

(module
  ;; Import memory and allocation
  (import "memory" "memory" (memory 16))
  (import "memory" "alloc" (func $alloc (param i32) (result i32)))
  (import "memory" "string_eq" (func $string_eq (param i32) (param i32) (result i32)))

  ;; Import lexer
  (import "lexer" "lexer_init" (func $lexer_init (param i32)))
  (import "lexer" "next_token" (func $next_token (result i32)))
  (import "lexer" "get_token_type" (func $get_token_type (result i32)))
  (import "lexer" "get_token_value" (func $get_token_value (result i32)))
  (import "lexer" "get_token_line" (func $get_token_line (result i32)))
  (import "lexer" "get_token_col" (func $get_token_col (result i32)))

  ;; Token type constants (must match lexer.wat)
  (global $TOK_EOF i32 (i32.const 0))
  (global $TOK_LPAREN i32 (i32.const 1))
  (global $TOK_RPAREN i32 (i32.const 2))
  (global $TOK_LBRACKET i32 (i32.const 3))
  (global $TOK_RBRACKET i32 (i32.const 4))
  (global $TOK_SYMBOL i32 (i32.const 5))
  (global $TOK_NUMBER i32 (i32.const 6))
  (global $TOK_STRING i32 (i32.const 7))
  (global $TOK_ERROR i32 (i32.const 8))

  ;; ============================================================
  ;; AST Node Type Constants (T016)
  ;; ============================================================

  (global $AST_NIL i32 (i32.const 0))
  (global $AST_CONS i32 (i32.const 1))
  (global $AST_SYMBOL i32 (i32.const 2))
  (global $AST_NUMBER i32 (i32.const 3))
  (global $AST_STRING i32 (i32.const 4))
  (global $AST_VECTOR i32 (i32.const 5))

  ;; Export node type constants
  (export "AST_NIL" (global $AST_NIL))
  (export "AST_CONS" (global $AST_CONS))
  (export "AST_SYMBOL" (global $AST_SYMBOL))
  (export "AST_NUMBER" (global $AST_NUMBER))
  (export "AST_STRING" (global $AST_STRING))
  (export "AST_VECTOR" (global $AST_VECTOR))

  ;; ============================================================
  ;; Parser State
  ;; ============================================================

  ;; Error flag and message
  (global $parse_error (mut i32) (i32.const 0))
  (global $error_line (mut i32) (i32.const 0))
  (global $error_col (mut i32) (i32.const 0))

  ;; Current token (cached from lexer)
  (global $current_token (mut i32) (i32.const 0))

  ;; NIL singleton (allocated once)
  (global $nil_node (mut i32) (i32.const 0))

  ;; ============================================================
  ;; Parser Initialization
  ;; ============================================================

  (func $parser_init (export "parser_init") (param $input_len i32)
    ;; Initialize lexer
    (call $lexer_init (local.get $input_len))

    ;; Clear error state
    (global.set $parse_error (i32.const 0))

    ;; Allocate NIL singleton if not yet done
    (if (i32.eqz (global.get $nil_node))
      (then
        (global.set $nil_node (call $alloc (i32.const 4)))
        (i32.store (global.get $nil_node) (global.get $AST_NIL)))
    )

    ;; Prime the token lookahead
    (global.set $current_token (call $next_token))
  )

  ;; ============================================================
  ;; AST Node Constructors (T017)
  ;; ============================================================

  ;; Get the NIL node
  (func $nil (export "nil") (result i32)
    (global.get $nil_node)
  )

  ;; Allocate a CONS cell
  (func $alloc_cons (export "alloc_cons") (param $car i32) (param $cdr i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 12)))
    (i32.store (local.get $node) (global.get $AST_CONS))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $car))
    (i32.store (i32.add (local.get $node) (i32.const 8)) (local.get $cdr))
    (local.get $node)
  )

  ;; Allocate a SYMBOL node
  (func $alloc_symbol (export "alloc_symbol") (param $id i32) (param $name i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 12)))
    (i32.store (local.get $node) (global.get $AST_SYMBOL))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $id))
    (i32.store (i32.add (local.get $node) (i32.const 8)) (local.get $name))
    (local.get $node)
  )

  ;; Allocate a NUMBER node
  (func $alloc_number (export "alloc_number") (param $value i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 8)))
    (i32.store (local.get $node) (global.get $AST_NUMBER))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $value))
    (local.get $node)
  )

  ;; Allocate a STRING node
  (func $alloc_string (export "alloc_string") (param $str_ptr i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 8)))
    (i32.store (local.get $node) (global.get $AST_STRING))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $str_ptr))
    (local.get $node)
  )

  ;; Allocate a VECTOR node
  (func $alloc_vector (export "alloc_vector") (param $len i32) (param $data i32) (result i32)
    (local $node i32)
    (local.set $node (call $alloc (i32.const 12)))
    (i32.store (local.get $node) (global.get $AST_VECTOR))
    (i32.store (i32.add (local.get $node) (i32.const 4)) (local.get $len))
    (i32.store (i32.add (local.get $node) (i32.const 8)) (local.get $data))
    (local.get $node)
  )

  ;; ============================================================
  ;; AST Node Accessors
  ;; ============================================================

  ;; Get node type
  (func $node_type (export "node_type") (param $node i32) (result i32)
    (i32.load (local.get $node))
  )

  ;; Get cons car
  (func $car (export "car") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  ;; Get cons cdr
  (func $cdr (export "cdr") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 8)))
  )

  ;; Get symbol id
  (func $symbol_id (export "symbol_id") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  ;; Get symbol name pointer
  (func $symbol_name (export "symbol_name") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 8)))
  )

  ;; Get number value
  (func $number_value (export "number_value") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  ;; Get string pointer
  (func $string_ptr (export "string_ptr") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  ;; Get vector length
  (func $vector_len (export "vector_len") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 4)))
  )

  ;; Get vector data pointer
  (func $vector_data (export "vector_data") (param $node i32) (result i32)
    (i32.load (i32.add (local.get $node) (i32.const 8)))
  )

  ;; ============================================================
  ;; Parser Helpers
  ;; ============================================================

  ;; Advance to next token
  (func $advance_token
    (global.set $current_token (call $next_token))
  )

  ;; Check if current token matches expected type
  (func $expect (param $type i32) (result i32)
    (i32.eq (global.get $current_token) (local.get $type))
  )

  ;; Set parse error
  (func $set_error (param $msg i32)
    (global.set $parse_error (local.get $msg))
    (global.set $error_line (call $get_token_line))
    (global.set $error_col (call $get_token_col))
  )

  ;; ============================================================
  ;; List Reading (T018)
  ;; ============================================================

  ;; Read a list: ( ... )
  ;; Precondition: current token is LPAREN (already consumed)
  ;; Builds list in reverse, then reverses
  (func $read_list (export "read_list") (result i32)
    (local $head i32)
    (local $elem i32)

    ;; Start with empty list
    (local.set $head (call $nil))

    ;; Read elements until RPAREN
    (block $done
      (loop $elements
        ;; Check for closing paren
        (br_if $done (call $expect (global.get $TOK_RPAREN)))

        ;; Check for EOF (error)
        (if (call $expect (global.get $TOK_EOF))
          (then
            (call $set_error (i32.const 1))  ;; unexpected EOF
            (return (call $nil)))
        )

        ;; Read element
        (local.set $elem (call $read))

        ;; Check for parse error
        (if (global.get $parse_error)
          (then (return (call $nil)))
        )

        ;; Prepend to list (building in reverse)
        (local.set $head (call $alloc_cons (local.get $elem) (local.get $head)))

        (br $elements)
      )
    )

    ;; Consume closing paren
    (call $advance_token)

    ;; Reverse the list
    (call $reverse_list (local.get $head))
  )

  ;; Reverse a list in place
  (func $reverse_list (param $list i32) (result i32)
    (local $prev i32)
    (local $current i32)
    (local $next i32)

    (local.set $prev (call $nil))
    (local.set $current (local.get $list))

    (block $done
      (loop $rev
        ;; Stop at NIL
        (br_if $done (i32.eq (call $node_type (local.get $current)) (global.get $AST_NIL)))

        ;; Save next
        (local.set $next (call $cdr (local.get $current)))

        ;; Reverse link
        (i32.store (i32.add (local.get $current) (i32.const 8)) (local.get $prev))

        ;; Advance
        (local.set $prev (local.get $current))
        (local.set $current (local.get $next))

        (br $rev)
      )
    )

    (local.get $prev)
  )

  ;; ============================================================
  ;; Vector Reading (T019)
  ;; ============================================================

  ;; Read a vector: [ ... ]
  ;; Precondition: current token is LBRACKET (already consumed)
  (func $read_vector (export "read_vector") (result i32)
    (local $list i32)
    (local $len i32)
    (local $data i32)
    (local $i i32)
    (local $current i32)

    ;; First read as list
    (local.set $list (call $nil))
    (local.set $len (i32.const 0))

    ;; Read elements until RBRACKET
    (block $done
      (loop $elements
        ;; Check for closing bracket
        (br_if $done (call $expect (global.get $TOK_RBRACKET)))

        ;; Check for EOF (error)
        (if (call $expect (global.get $TOK_EOF))
          (then
            (call $set_error (i32.const 2))  ;; unexpected EOF in vector
            (return (call $nil)))
        )

        ;; Read element
        (local.set $list
          (call $alloc_cons (call $read) (local.get $list)))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))

        ;; Check for parse error
        (if (global.get $parse_error)
          (then (return (call $nil)))
        )

        (br $elements)
      )
    )

    ;; Consume closing bracket
    (call $advance_token)

    ;; Reverse the list
    (local.set $list (call $reverse_list (local.get $list)))

    ;; Allocate array for vector data
    (local.set $data (call $alloc (i32.mul (local.get $len) (i32.const 4))))

    ;; Copy list elements to array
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

    ;; Create vector node
    (call $alloc_vector (local.get $len) (local.get $data))
  )

  ;; ============================================================
  ;; Main Read Dispatcher (T020)
  ;; ============================================================

  ;; Read a single expression
  (func $read (export "read") (result i32)
    (local $tok i32)
    (local $value i32)

    (local.set $tok (global.get $current_token))

    ;; LPAREN -> read list
    (if (i32.eq (local.get $tok) (global.get $TOK_LPAREN))
      (then
        (call $advance_token)
        (return (call $read_list)))
    )

    ;; LBRACKET -> read vector
    (if (i32.eq (local.get $tok) (global.get $TOK_LBRACKET))
      (then
        (call $advance_token)
        (return (call $read_vector)))
    )

    ;; NUMBER -> number node
    (if (i32.eq (local.get $tok) (global.get $TOK_NUMBER))
      (then
        (local.set $value (call $get_token_value))
        (call $advance_token)
        (return (call $alloc_number (local.get $value))))
    )

    ;; STRING -> string node
    (if (i32.eq (local.get $tok) (global.get $TOK_STRING))
      (then
        (local.set $value (call $get_token_value))
        (call $advance_token)
        (return (call $alloc_string (local.get $value))))
    )

    ;; SYMBOL -> symbol node (use symbol table later, for now just store name)
    (if (i32.eq (local.get $tok) (global.get $TOK_SYMBOL))
      (then
        (local.set $value (call $get_token_value))
        (call $advance_token)
        ;; For now, symbol ID is 0 (will be assigned by symbol table)
        (return (call $alloc_symbol (i32.const 0) (local.get $value))))
    )

    ;; EOF
    (if (i32.eq (local.get $tok) (global.get $TOK_EOF))
      (then
        (return (call $nil)))
    )

    ;; Error: unexpected token
    (call $set_error (i32.const 3))
    (call $nil)
  )

  ;; ============================================================
  ;; Read Multiple Forms (T021)
  ;; ============================================================

  ;; Read all top-level forms, return as list
  (func $read_all (export "read_all") (result i32)
    (local $head i32)
    (local $tail i32)
    (local $form i32)
    (local $new_cell i32)

    ;; Start with empty list
    (local.set $head (call $nil))
    (local.set $tail (call $nil))

    (block $done
      (loop $forms
        ;; Check for EOF
        (br_if $done (call $expect (global.get $TOK_EOF)))

        ;; Read a form
        (local.set $form (call $read))

        ;; Check for parse error
        (if (global.get $parse_error)
          (then (return (local.get $head)))
        )

        ;; Create new cell
        (local.set $new_cell (call $alloc_cons (local.get $form) (call $nil)))

        ;; Append to list
        (if (i32.eq (call $node_type (local.get $head)) (global.get $AST_NIL))
          (then
            ;; First element
            (local.set $head (local.get $new_cell))
            (local.set $tail (local.get $new_cell)))
          (else
            ;; Append to tail
            (i32.store (i32.add (local.get $tail) (i32.const 8)) (local.get $new_cell))
            (local.set $tail (local.get $new_cell)))
        )

        (br $forms)
      )
    )

    (local.get $head)
  )

  ;; ============================================================
  ;; Error Handling
  ;; ============================================================

  (func $has_error (export "has_error") (result i32)
    (i32.ne (global.get $parse_error) (i32.const 0))
  )

  (func $get_error_code (export "get_error_code") (result i32)
    (global.get $parse_error)
  )

  (func $get_error_line (export "get_error_line") (result i32)
    (global.get $error_line)
  )

  (func $get_error_col (export "get_error_col") (result i32)
    (global.get $error_col)
  )
)

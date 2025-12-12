;; lexer.wat - Tokenizer for Cantrip s-expressions
;;
;; Token Types (T009):
;;   0: EOF
;;   1: LPAREN    '('
;;   2: RPAREN    ')'
;;   3: LBRACKET  '['
;;   4: RBRACKET  ']'
;;   5: SYMBOL    identifier
;;   6: NUMBER    integer literal
;;   7: STRING    "quoted string"
;;   8: ERROR     lexer error
;;
;; Token format in memory:
;;   [i32 type][i32 value/ptr][i32 line][i32 col]

(module
  ;; Import memory module
  (import "memory" "memory" (memory 16))
  (import "memory" "read_byte" (func $read_byte (result i32)))
  (import "memory" "peek_byte" (func $peek_byte (result i32)))
  (import "memory" "peek_byte_ahead" (func $peek_byte_ahead (param i32) (result i32)))
  (import "memory" "get_input_pos" (func $get_input_pos (result i32)))
  (import "memory" "set_input_pos" (func $set_input_pos (param i32)))
  (import "memory" "alloc" (func $alloc (param i32) (result i32)))
  (import "memory" "make_string" (func $make_string (param i32) (result i32)))
  (import "memory" "copy_input_string" (func $copy_input_string (param i32) (param i32) (result i32)))

  ;; ============================================================
  ;; Token Type Constants (T009)
  ;; ============================================================

  (global $TOK_EOF i32 (i32.const 0))
  (global $TOK_LPAREN i32 (i32.const 1))
  (global $TOK_RPAREN i32 (i32.const 2))
  (global $TOK_LBRACKET i32 (i32.const 3))
  (global $TOK_RBRACKET i32 (i32.const 4))
  (global $TOK_SYMBOL i32 (i32.const 5))
  (global $TOK_NUMBER i32 (i32.const 6))
  (global $TOK_STRING i32 (i32.const 7))
  (global $TOK_ERROR i32 (i32.const 8))

  ;; Export token type constants
  (export "TOK_EOF" (global $TOK_EOF))
  (export "TOK_LPAREN" (global $TOK_LPAREN))
  (export "TOK_RPAREN" (global $TOK_RPAREN))
  (export "TOK_LBRACKET" (global $TOK_LBRACKET))
  (export "TOK_RBRACKET" (global $TOK_RBRACKET))
  (export "TOK_SYMBOL" (global $TOK_SYMBOL))
  (export "TOK_NUMBER" (global $TOK_NUMBER))
  (export "TOK_STRING" (global $TOK_STRING))
  (export "TOK_ERROR" (global $TOK_ERROR))

  ;; ============================================================
  ;; Lexer State
  ;; ============================================================

  ;; Current line number (1-indexed)
  (global $line (mut i32) (i32.const 1))

  ;; Current column number (1-indexed)
  (global $col (mut i32) (i32.const 1))

  ;; Token storage (reused for each token)
  ;; [type, value, line, col]
  (global $token_type (mut i32) (i32.const 0))
  (global $token_value (mut i32) (i32.const 0))
  (global $token_line (mut i32) (i32.const 0))
  (global $token_col (mut i32) (i32.const 0))

  ;; Input end position
  (global $input_end (mut i32) (i32.const 0x1000))

  ;; ============================================================
  ;; Lexer Initialization
  ;; ============================================================

  ;; Initialize lexer with input length
  (func $lexer_init (export "lexer_init") (param $len i32)
    (global.set $line (i32.const 1))
    (global.set $col (i32.const 1))
    (global.set $input_end (local.get $len))
    (call $set_input_pos (i32.const 0))
  )

  ;; ============================================================
  ;; Character Classification
  ;; ============================================================

  ;; Is whitespace? (space, tab, newline, carriage return)
  (func $is_whitespace (param $c i32) (result i32)
    (i32.or
      (i32.or
        (i32.eq (local.get $c) (i32.const 32))   ;; space
        (i32.eq (local.get $c) (i32.const 9)))   ;; tab
      (i32.or
        (i32.eq (local.get $c) (i32.const 10))   ;; newline
        (i32.eq (local.get $c) (i32.const 13)))) ;; carriage return
  )

  ;; Is digit? (0-9)
  (func $is_digit (param $c i32) (result i32)
    (i32.and
      (i32.ge_u (local.get $c) (i32.const 48))   ;; '0'
      (i32.le_u (local.get $c) (i32.const 57)))  ;; '9'
  )

  ;; Is alphabetic? (a-z, A-Z)
  (func $is_alpha (param $c i32) (result i32)
    (i32.or
      (i32.and
        (i32.ge_u (local.get $c) (i32.const 65))   ;; 'A'
        (i32.le_u (local.get $c) (i32.const 90)))  ;; 'Z'
      (i32.and
        (i32.ge_u (local.get $c) (i32.const 97))   ;; 'a'
        (i32.le_u (local.get $c) (i32.const 122)))) ;; 'z'
  )

  ;; Is symbol start? (alphabetic or special chars: _!?*+-/<>=)
  (func $is_symbol_start (param $c i32) (result i32)
    (i32.or
      (call $is_alpha (local.get $c))
      (i32.or
        (i32.eq (local.get $c) (i32.const 95))    ;; '_'
        (i32.or
          (i32.eq (local.get $c) (i32.const 33))  ;; '!'
          (i32.or
            (i32.eq (local.get $c) (i32.const 63))  ;; '?'
            (i32.or
              (i32.eq (local.get $c) (i32.const 42))  ;; '*'
              (i32.or
                (i32.eq (local.get $c) (i32.const 43))  ;; '+'
                (i32.or
                  (i32.eq (local.get $c) (i32.const 45))  ;; '-'
                  (i32.or
                    (i32.eq (local.get $c) (i32.const 47))  ;; '/'
                    (i32.or
                      (i32.eq (local.get $c) (i32.const 60))  ;; '<'
                      (i32.or
                        (i32.eq (local.get $c) (i32.const 62))  ;; '>'
                        (i32.eq (local.get $c) (i32.const 61)))))))))))) ;; '='
  )

  ;; Is symbol continuation? (symbol start + digit)
  (func $is_symbol_char (param $c i32) (result i32)
    (i32.or
      (call $is_symbol_start (local.get $c))
      (call $is_digit (local.get $c)))
  )

  ;; ============================================================
  ;; Character Reading with Position Tracking (T011)
  ;; ============================================================

  ;; Peek at current character
  (func $peek (export "peek") (result i32)
    (if (result i32)
      (i32.ge_u (call $get_input_pos) (global.get $input_end))
      (then (i32.const -1))
      (else (call $peek_byte))
    )
  )

  ;; Advance one character, updating line/col
  (func $advance (export "advance") (result i32)
    (local $c i32)

    ;; Check for EOF
    (if (i32.ge_u (call $get_input_pos) (global.get $input_end))
      (then (return (i32.const -1)))
    )

    ;; Read character
    (local.set $c (call $read_byte))

    ;; Update position tracking
    (if (i32.eq (local.get $c) (i32.const 10))  ;; newline
      (then
        (global.set $line (i32.add (global.get $line) (i32.const 1)))
        (global.set $col (i32.const 1)))
      (else
        (global.set $col (i32.add (global.get $col) (i32.const 1))))
    )

    (local.get $c)
  )

  ;; ============================================================
  ;; Skip Whitespace and Comments (T010)
  ;; ============================================================

  ;; Skip whitespace characters
  (func $skip_whitespace (export "skip_whitespace")
    (local $c i32)
    (block $done
      (loop $skip
        (local.set $c (call $peek))

        ;; Check for EOF
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))

        ;; Check for whitespace
        (br_if $done (i32.eqz (call $is_whitespace (local.get $c))))

        ;; Consume and continue
        (drop (call $advance))
        (br $skip)
      )
    )
  )

  ;; Skip line comment (from ; to end of line)
  (func $skip_comment (export "skip_comment")
    (local $c i32)

    ;; Consume the semicolon
    (drop (call $advance))

    (block $done
      (loop $skip
        (local.set $c (call $peek))

        ;; Stop at EOF
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))

        ;; Stop at newline (don't consume it, let skip_whitespace handle it)
        (br_if $done (i32.eq (local.get $c) (i32.const 10)))

        ;; Consume and continue
        (drop (call $advance))
        (br $skip)
      )
    )
  )

  ;; Skip all whitespace and comments
  (func $skip_ws_and_comments (export "skip_ws_and_comments")
    (local $c i32)
    (block $done
      (loop $skip
        ;; Skip whitespace first
        (call $skip_whitespace)

        ;; Check for comment
        (local.set $c (call $peek))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))

        ;; If semicolon, skip comment and repeat
        (if (i32.eq (local.get $c) (i32.const 59))  ;; ';'
          (then
            (call $skip_comment)
            (br $skip))
        )

        ;; No more whitespace or comments
      )
    )
  )

  ;; ============================================================
  ;; Token Readers (T012-T014)
  ;; ============================================================

  ;; Read a symbol (T012)
  (func $read_symbol (export "read_symbol") (result i32)
    (local $start i32)
    (local $c i32)

    ;; Record start position
    (local.set $start (call $get_input_pos))

    ;; Read symbol characters
    (block $done
      (loop $read
        (local.set $c (call $peek))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))
        (br_if $done (i32.eqz (call $is_symbol_char (local.get $c))))
        (drop (call $advance))
        (br $read)
      )
    )

    ;; Create string from symbol text
    (call $copy_input_string (local.get $start) (call $get_input_pos))
  )

  ;; Read a number (T013)
  ;; Returns i32 value, supports negative numbers
  (func $read_number (export "read_number") (result i32)
    (local $value i32)
    (local $negative i32)
    (local $c i32)

    (local.set $value (i32.const 0))
    (local.set $negative (i32.const 0))

    ;; Check for negative sign
    (local.set $c (call $peek))
    (if (i32.eq (local.get $c) (i32.const 45))  ;; '-'
      (then
        (local.set $negative (i32.const 1))
        (drop (call $advance)))
    )

    ;; Read digits
    (block $done
      (loop $read
        (local.set $c (call $peek))
        (br_if $done (i32.lt_s (local.get $c) (i32.const 0)))
        (br_if $done (i32.eqz (call $is_digit (local.get $c))))

        ;; value = value * 10 + digit
        (local.set $value
          (i32.add
            (i32.mul (local.get $value) (i32.const 10))
            (i32.sub (local.get $c) (i32.const 48))))

        (drop (call $advance))
        (br $read)
      )
    )

    ;; Apply sign
    (if (result i32) (local.get $negative)
      (then (i32.sub (i32.const 0) (local.get $value)))
      (else (local.get $value))
    )
  )

  ;; Read a string literal (T014)
  ;; Returns pointer to string struct
  (func $read_string (export "read_string") (result i32)
    (local $start i32)
    (local $c i32)
    (local $str i32)
    (local $len i32)
    (local $i i32)
    (local $dst i32)
    (local $src i32)

    ;; Skip opening quote
    (drop (call $advance))

    ;; Record start of string content
    (local.set $start (call $get_input_pos))

    ;; Find end quote, counting length
    (local.set $len (i32.const 0))
    (block $done
      (loop $scan
        (local.set $c (call $peek))

        ;; EOF in string = error
        (if (i32.lt_s (local.get $c) (i32.const 0))
          (then
            (global.set $token_type (global.get $TOK_ERROR))
            (return (i32.const 0)))
        )

        ;; End quote found
        (br_if $done (i32.eq (local.get $c) (i32.const 34)))  ;; '"'

        ;; Handle escape sequences
        (if (i32.eq (local.get $c) (i32.const 92))  ;; '\\'
          (then
            ;; Skip backslash
            (drop (call $advance))
            ;; Escaped char counts as one
            (drop (call $advance))
            (local.set $len (i32.add (local.get $len) (i32.const 1)))
            (br $scan))
        )

        ;; Regular character
        (drop (call $advance))
        (local.set $len (i32.add (local.get $len) (i32.const 1)))
        (br $scan)
      )
    )

    ;; Skip closing quote
    (drop (call $advance))

    ;; Allocate string
    (local.set $str (call $make_string (local.get $len)))
    (local.set $dst (i32.add (local.get $str) (i32.const 4)))

    ;; Copy with escape processing
    (local.set $src (local.get $start))
    (local.set $i (i32.const 0))
    (block $copy_done
      (loop $copy
        (br_if $copy_done (i32.ge_u (local.get $i) (local.get $len)))

        (local.set $c (i32.load8_u (local.get $src)))

        ;; Handle escape
        (if (i32.eq (local.get $c) (i32.const 92))  ;; '\\'
          (then
            (local.set $src (i32.add (local.get $src) (i32.const 1)))
            (local.set $c (i32.load8_u (local.get $src)))

            ;; Translate escape codes
            (if (i32.eq (local.get $c) (i32.const 110))  ;; 'n'
              (then (local.set $c (i32.const 10))))     ;; newline
            (if (i32.eq (local.get $c) (i32.const 116))  ;; 't'
              (then (local.set $c (i32.const 9))))      ;; tab
            (if (i32.eq (local.get $c) (i32.const 114))  ;; 'r'
              (then (local.set $c (i32.const 13))))     ;; carriage return
            ;; \\ and \" remain as-is
          )
        )

        ;; Store character
        (i32.store8 (local.get $dst) (local.get $c))

        (local.set $src (i32.add (local.get $src) (i32.const 1)))
        (local.set $dst (i32.add (local.get $dst) (i32.const 1)))
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )

    (local.get $str)
  )

  ;; ============================================================
  ;; Main Token Dispatcher (T015)
  ;; ============================================================

  ;; Get next token, stores in token_* globals
  ;; Returns token type
  (func $next_token (export "next_token") (result i32)
    (local $c i32)
    (local $c2 i32)

    ;; Skip whitespace and comments
    (call $skip_ws_and_comments)

    ;; Record position
    (global.set $token_line (global.get $line))
    (global.set $token_col (global.get $col))

    ;; Peek at next character
    (local.set $c (call $peek))

    ;; EOF
    (if (i32.lt_s (local.get $c) (i32.const 0))
      (then
        (global.set $token_type (global.get $TOK_EOF))
        (global.set $token_value (i32.const 0))
        (return (global.get $TOK_EOF)))
    )

    ;; LPAREN '('
    (if (i32.eq (local.get $c) (i32.const 40))
      (then
        (drop (call $advance))
        (global.set $token_type (global.get $TOK_LPAREN))
        (global.set $token_value (i32.const 0))
        (return (global.get $TOK_LPAREN)))
    )

    ;; RPAREN ')'
    (if (i32.eq (local.get $c) (i32.const 41))
      (then
        (drop (call $advance))
        (global.set $token_type (global.get $TOK_RPAREN))
        (global.set $token_value (i32.const 0))
        (return (global.get $TOK_RPAREN)))
    )

    ;; LBRACKET '['
    (if (i32.eq (local.get $c) (i32.const 91))
      (then
        (drop (call $advance))
        (global.set $token_type (global.get $TOK_LBRACKET))
        (global.set $token_value (i32.const 0))
        (return (global.get $TOK_LBRACKET)))
    )

    ;; RBRACKET ']'
    (if (i32.eq (local.get $c) (i32.const 93))
      (then
        (drop (call $advance))
        (global.set $token_type (global.get $TOK_RBRACKET))
        (global.set $token_value (i32.const 0))
        (return (global.get $TOK_RBRACKET)))
    )

    ;; STRING '"...'
    (if (i32.eq (local.get $c) (i32.const 34))
      (then
        (global.set $token_type (global.get $TOK_STRING))
        (global.set $token_value (call $read_string))
        (return (global.get $TOK_STRING)))
    )

    ;; NUMBER or negative number
    ;; Check: digit, or '-' followed by digit
    (if (i32.or
          (call $is_digit (local.get $c))
          (i32.and
            (i32.eq (local.get $c) (i32.const 45))  ;; '-'
            (call $is_digit (call $peek_byte_ahead (i32.const 1)))))
      (then
        (global.set $token_type (global.get $TOK_NUMBER))
        (global.set $token_value (call $read_number))
        (return (global.get $TOK_NUMBER)))
    )

    ;; SYMBOL
    (if (call $is_symbol_start (local.get $c))
      (then
        (global.set $token_type (global.get $TOK_SYMBOL))
        (global.set $token_value (call $read_symbol))
        (return (global.get $TOK_SYMBOL)))
    )

    ;; Unknown character - error
    (drop (call $advance))
    (global.set $token_type (global.get $TOK_ERROR))
    (global.set $token_value (local.get $c))
    (global.get $TOK_ERROR)
  )

  ;; ============================================================
  ;; Token Accessors
  ;; ============================================================

  (func $get_token_type (export "get_token_type") (result i32)
    (global.get $token_type)
  )

  (func $get_token_value (export "get_token_value") (result i32)
    (global.get $token_value)
  )

  (func $get_token_line (export "get_token_line") (result i32)
    (global.get $token_line)
  )

  (func $get_token_col (export "get_token_col") (result i32)
    (global.get $token_col)
  )

  ;; Get current line/col for error reporting
  (func $get_line (export "get_line") (result i32)
    (global.get $line)
  )

  (func $get_col (export "get_col") (result i32)
    (global.get $col)
  )
)

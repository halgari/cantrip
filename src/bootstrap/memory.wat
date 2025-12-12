;; memory.wat - Linear memory layout and allocation for bootstrap compiler
;;
;; Memory Layout:
;;   0x0000 - 0x0FFF: Input buffer (4KB, source code)
;;   0x1000 - 0x1FFF: Output buffer (4KB, WAT output)
;;   0x2000+:         Heap (IR nodes, symbol table)

(module
  ;; Import memory from host or define locally
  (memory (export "memory") 16)  ;; 16 pages = 1MB

  ;; ============================================================
  ;; Constants
  ;; ============================================================

  (global $INPUT_START i32 (i32.const 0x0000))
  (global $INPUT_END i32 (i32.const 0x1000))
  (global $OUTPUT_START i32 (i32.const 0x1000))
  (global $OUTPUT_END i32 (i32.const 0x2000))
  (global $HEAP_START i32 (i32.const 0x2000))

  ;; ============================================================
  ;; Mutable State
  ;; ============================================================

  ;; Current position in input buffer
  (global $input_pos (mut i32) (i32.const 0x0000))

  ;; Current position in output buffer
  (global $output_pos (mut i32) (i32.const 0x1000))

  ;; Heap allocation pointer (bump allocator)
  (global $heap_ptr (mut i32) (i32.const 0x2000))

  ;; ============================================================
  ;; Heap Allocation (T007)
  ;; ============================================================

  ;; Allocate n bytes from heap, returns pointer to allocated block
  ;; Simple bump allocator - no deallocation (bootstrap is short-lived)
  (func $alloc (export "alloc") (param $size i32) (result i32)
    (local $ptr i32)

    ;; Save current heap pointer
    (local.set $ptr (global.get $heap_ptr))

    ;; Align to 4-byte boundary for word alignment
    (local.set $size
      (i32.and
        (i32.add (local.get $size) (i32.const 3))
        (i32.const -4)))

    ;; Bump the pointer
    (global.set $heap_ptr
      (i32.add (global.get $heap_ptr) (local.get $size)))

    ;; Return allocated address
    (local.get $ptr)
  )

  ;; Reset heap to initial state (for testing)
  (func $heap_reset (export "heap_reset")
    (global.set $heap_ptr (global.get $HEAP_START))
  )

  ;; Get current heap usage
  (func $heap_used (export "heap_used") (result i32)
    (i32.sub (global.get $heap_ptr) (global.get $HEAP_START))
  )

  ;; ============================================================
  ;; Input Buffer Operations (T008)
  ;; ============================================================

  ;; Read a byte from input at current position
  ;; Returns -1 if at end of input
  (func $read_byte (export "read_byte") (result i32)
    (local $byte i32)

    ;; Check if at end
    (if (result i32)
      (i32.ge_u (global.get $input_pos) (global.get $INPUT_END))
      (then (i32.const -1))
      (else
        ;; Load byte and advance position
        (local.set $byte
          (i32.load8_u (global.get $input_pos)))
        (global.set $input_pos
          (i32.add (global.get $input_pos) (i32.const 1)))
        (local.get $byte)
      )
    )
  )

  ;; Peek at byte without consuming (returns -1 at end)
  (func $peek_byte (export "peek_byte") (result i32)
    (if (result i32)
      (i32.ge_u (global.get $input_pos) (global.get $INPUT_END))
      (then (i32.const -1))
      (else (i32.load8_u (global.get $input_pos)))
    )
  )

  ;; Peek at byte n positions ahead (returns -1 if out of bounds)
  (func $peek_byte_ahead (export "peek_byte_ahead") (param $n i32) (result i32)
    (local $pos i32)
    (local.set $pos
      (i32.add (global.get $input_pos) (local.get $n)))

    (if (result i32)
      (i32.ge_u (local.get $pos) (global.get $INPUT_END))
      (then (i32.const -1))
      (else (i32.load8_u (local.get $pos)))
    )
  )

  ;; Get current input position
  (func $get_input_pos (export "get_input_pos") (result i32)
    (global.get $input_pos)
  )

  ;; Set input position (for backtracking)
  (func $set_input_pos (export "set_input_pos") (param $pos i32)
    (global.set $input_pos (local.get $pos))
  )

  ;; Set input length (called by host after writing source)
  (func $set_input_len (export "set_input_len") (param $len i32)
    ;; Reset input position to start
    (global.set $input_pos (global.get $INPUT_START))
    ;; Store end marker (INPUT_START + len)
    ;; We repurpose INPUT_END as a mutable value by storing it
    ;; Actually, just check against the provided length in the lexer
  )

  ;; ============================================================
  ;; Output Buffer Operations (T008)
  ;; ============================================================

  ;; Write a single byte to output
  (func $write_byte (export "write_byte") (param $byte i32)
    ;; Check bounds
    (if (i32.lt_u (global.get $output_pos) (global.get $OUTPUT_END))
      (then
        (i32.store8 (global.get $output_pos) (local.get $byte))
        (global.set $output_pos
          (i32.add (global.get $output_pos) (i32.const 1)))
      )
    )
  )

  ;; Write a string from heap to output
  ;; String format: [i32 length][bytes...]
  (func $write_string (export "write_string") (param $str_ptr i32)
    (local $len i32)
    (local $i i32)
    (local $byte i32)

    ;; Read length
    (local.set $len (i32.load (local.get $str_ptr)))

    ;; Copy bytes
    (local.set $i (i32.const 0))
    (block $done
      (loop $copy
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))

        ;; Read byte from string data (after length field)
        (local.set $byte
          (i32.load8_u
            (i32.add
              (i32.add (local.get $str_ptr) (i32.const 4))
              (local.get $i))))

        ;; Write to output
        (call $write_byte (local.get $byte))

        ;; Increment counter
        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )
  )

  ;; Write a C-style null-terminated string literal
  (func $write_cstr (export "write_cstr") (param $ptr i32)
    (local $byte i32)
    (block $done
      (loop $copy
        (local.set $byte (i32.load8_u (local.get $ptr)))
        (br_if $done (i32.eqz (local.get $byte)))
        (call $write_byte (local.get $byte))
        (local.set $ptr (i32.add (local.get $ptr) (i32.const 1)))
        (br $copy)
      )
    )
  )

  ;; Write an i32 as decimal string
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

    ;; Find highest power of 10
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

  ;; Write a newline
  (func $write_newline (export "write_newline")
    (call $write_byte (i32.const 10))  ;; '\n'
  )

  ;; Write spaces for indentation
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

  ;; Get current output length
  (func $get_output_len (export "get_output_len") (result i32)
    (i32.sub (global.get $output_pos) (global.get $OUTPUT_START))
  )

  ;; Reset output buffer
  (func $reset_output (export "reset_output")
    (global.set $output_pos (global.get $OUTPUT_START))
  )

  ;; ============================================================
  ;; String Utilities
  ;; ============================================================

  ;; Allocate and create a string from bytes
  ;; Returns pointer to string struct: [i32 length][bytes...]
  (func $make_string (export "make_string") (param $len i32) (result i32)
    (local $ptr i32)

    ;; Allocate: 4 bytes for length + len bytes for data
    (local.set $ptr (call $alloc (i32.add (i32.const 4) (local.get $len))))

    ;; Store length
    (i32.store (local.get $ptr) (local.get $len))

    ;; Return pointer (caller writes data at ptr+4)
    (local.get $ptr)
  )

  ;; Get string length
  (func $string_len (export "string_len") (param $str i32) (result i32)
    (i32.load (local.get $str))
  )

  ;; Get pointer to string data
  (func $string_data (export "string_data") (param $str i32) (result i32)
    (i32.add (local.get $str) (i32.const 4))
  )

  ;; Compare two strings for equality
  (func $string_eq (export "string_eq") (param $s1 i32) (param $s2 i32) (result i32)
    (local $len1 i32)
    (local $len2 i32)
    (local $i i32)

    (local.set $len1 (i32.load (local.get $s1)))
    (local.set $len2 (i32.load (local.get $s2)))

    ;; Different lengths = not equal
    (if (i32.ne (local.get $len1) (local.get $len2))
      (then (return (i32.const 0)))
    )

    ;; Compare bytes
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

    ;; All bytes matched
    (i32.const 1)
  )

  ;; Copy string from input buffer to heap
  ;; Returns pointer to new string
  (func $copy_input_string (export "copy_input_string") (param $start i32) (param $end i32) (result i32)
    (local $len i32)
    (local $str i32)
    (local $i i32)

    (local.set $len (i32.sub (local.get $end) (local.get $start)))
    (local.set $str (call $make_string (local.get $len)))

    ;; Copy bytes
    (local.set $i (i32.const 0))
    (block $done
      (loop $copy
        (br_if $done (i32.ge_u (local.get $i) (local.get $len)))

        (i32.store8
          (i32.add (i32.add (local.get $str) (i32.const 4)) (local.get $i))
          (i32.load8_u (i32.add (local.get $start) (local.get $i))))

        (local.set $i (i32.add (local.get $i) (i32.const 1)))
        (br $copy)
      )
    )

    (local.get $str)
  )
)

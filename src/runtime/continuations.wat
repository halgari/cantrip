;; continuations.wat - Runtime support for delimited continuations
;;
;; This module provides the runtime infrastructure for Cantrip's
;; multishot delimited continuation system.
;;
;; Implementation strategy: CPS-based with copy-on-invoke
;;
;; Key concepts:
;; - Handler: A continuation delimiter identified by a prompt value
;; - Frame: A saved execution context (locals, return point)
;; - Continuation: Captured frames from raise point to handler
;;
;; Memory Layout:
;; - Handler stack: linked list, global $current_handler
;; - Frames: heap-allocated structs
;; - Continuations: reference captured frames

(module
  ;; Memory for continuation data
  ;; In a linked module, this would be imported from the main runtime
  (memory (export "memory") 2)

  ;; ============================================================
  ;; Constants
  ;; ============================================================

  (global $TYPE_HANDLER i32 (i32.const 10))
  (global $TYPE_FRAME i32 (i32.const 11))
  (global $TYPE_CONTINUATION i32 (i32.const 12))

  ;; ============================================================
  ;; Global State
  ;; ============================================================

  ;; Current handler (top of handler stack)
  ;; Stored as i32 pointer, 0 = no handler
  (global $current_handler (mut i32) (i32.const 0))

  ;; Heap pointer for allocations
  (global $cont_heap_ptr (mut i32) (i32.const 0x8000))

  ;; ============================================================
  ;; Memory Allocation
  ;; ============================================================

  (func $cont_alloc (param $size i32) (result i32)
    (local $ptr i32)
    (local.set $ptr (global.get $cont_heap_ptr))
    (global.set $cont_heap_ptr
      (i32.add (global.get $cont_heap_ptr)
        (i32.and (i32.add (local.get $size) (i32.const 7)) (i32.const -8))))
    (local.get $ptr)
  )

  ;; ============================================================
  ;; Handler Operations
  ;; ============================================================

  ;; Handler layout:
  ;; [0]: type tag (TYPE_HANDLER)
  ;; [4]: prompt (i32 - any value that identifies this handler)
  ;; [8]: parent handler (i32 pointer)
  ;; [12]: saved frame pointer (i32)
  ;; Total: 16 bytes

  ;; Push a new handler onto the stack
  ;; Returns the handler pointer
  (func $push_handler (export "push_handler")
    (param $prompt i32)
    (result i32)
    (local $handler i32)

    ;; Allocate handler struct
    (local.set $handler (call $cont_alloc (i32.const 16)))

    ;; Initialize fields
    (i32.store (local.get $handler) (global.get $TYPE_HANDLER))
    (i32.store (i32.add (local.get $handler) (i32.const 4)) (local.get $prompt))
    (i32.store (i32.add (local.get $handler) (i32.const 8)) (global.get $current_handler))
    (i32.store (i32.add (local.get $handler) (i32.const 12)) (i32.const 0))

    ;; Set as current
    (global.set $current_handler (local.get $handler))

    (local.get $handler)
  )

  ;; Pop the current handler
  ;; Returns the popped handler's prompt
  (func $pop_handler (export "pop_handler") (result i32)
    (local $handler i32)
    (local $prompt i32)

    (local.set $handler (global.get $current_handler))
    (if (i32.eqz (local.get $handler))
      (then (unreachable))  ;; No handler to pop
    )

    ;; Save prompt
    (local.set $prompt (i32.load (i32.add (local.get $handler) (i32.const 4))))

    ;; Pop by restoring parent
    (global.set $current_handler
      (i32.load (i32.add (local.get $handler) (i32.const 8))))

    (local.get $prompt)
  )

  ;; Find handler matching prompt
  ;; Returns handler pointer, or 0 if not found
  (func $find_handler (export "find_handler")
    (param $prompt i32)
    (result i32)
    (local $handler i32)
    (local $handler_prompt i32)

    (local.set $handler (global.get $current_handler))

    (block $done
      (loop $search
        ;; No more handlers?
        (br_if $done (i32.eqz (local.get $handler)))

        ;; Get this handler's prompt
        (local.set $handler_prompt
          (i32.load (i32.add (local.get $handler) (i32.const 4))))

        ;; Match? (prompt == 0 is wildcard, matches any)
        (if (i32.or
              (i32.eq (local.get $handler_prompt) (local.get $prompt))
              (i32.eqz (local.get $handler_prompt)))
          (then (return (local.get $handler)))
        )

        ;; Try parent
        (local.set $handler
          (i32.load (i32.add (local.get $handler) (i32.const 8))))
        (br $search)
      )
    )

    (i32.const 0)  ;; Not found
  )

  ;; Get current handler
  (func $get_current_handler (export "get_current_handler") (result i32)
    (global.get $current_handler)
  )

  ;; ============================================================
  ;; Frame Operations
  ;; ============================================================

  ;; Frame layout:
  ;; [0]: type tag (TYPE_FRAME)
  ;; [4]: next frame (i32 pointer to parent)
  ;; [8]: return point (i32 - identifies where to resume)
  ;; [12]: locals count (i32)
  ;; [16+]: locals array (n * i32)

  ;; Create a new frame
  (func $create_frame (export "create_frame")
    (param $return_point i32)
    (param $locals_count i32)
    (result i32)
    (local $frame i32)
    (local $size i32)

    ;; Calculate size: 16 (header) + locals_count * 4
    (local.set $size
      (i32.add (i32.const 16) (i32.mul (local.get $locals_count) (i32.const 4))))

    (local.set $frame (call $cont_alloc (local.get $size)))

    ;; Initialize header
    (i32.store (local.get $frame) (global.get $TYPE_FRAME))
    (i32.store (i32.add (local.get $frame) (i32.const 4)) (i32.const 0))  ;; next
    (i32.store (i32.add (local.get $frame) (i32.const 8)) (local.get $return_point))
    (i32.store (i32.add (local.get $frame) (i32.const 12)) (local.get $locals_count))

    (local.get $frame)
  )

  ;; Get local from frame
  (func $frame_get_local (export "frame_get_local")
    (param $frame i32)
    (param $idx i32)
    (result i32)
    (i32.load
      (i32.add (local.get $frame)
        (i32.add (i32.const 16) (i32.mul (local.get $idx) (i32.const 4)))))
  )

  ;; Set local in frame
  (func $frame_set_local (export "frame_set_local")
    (param $frame i32)
    (param $idx i32)
    (param $value i32)
    (i32.store
      (i32.add (local.get $frame)
        (i32.add (i32.const 16) (i32.mul (local.get $idx) (i32.const 4))))
      (local.get $value))
  )

  ;; Get return point from frame
  (func $frame_get_return_point (export "frame_get_return_point")
    (param $frame i32)
    (result i32)
    (i32.load (i32.add (local.get $frame) (i32.const 8)))
  )

  ;; Link frames
  (func $frame_set_next (export "frame_set_next")
    (param $frame i32)
    (param $next i32)
    (i32.store (i32.add (local.get $frame) (i32.const 4)) (local.get $next))
  )

  ;; Get next frame
  (func $frame_get_next (export "frame_get_next")
    (param $frame i32)
    (result i32)
    (i32.load (i32.add (local.get $frame) (i32.const 4)))
  )

  ;; ============================================================
  ;; Continuation Operations
  ;; ============================================================

  ;; Continuation layout:
  ;; [0]: type tag (TYPE_CONTINUATION)
  ;; [4]: frames (i32 pointer to frame chain)
  ;; [8]: handler (i32 pointer to target handler)
  ;; [12]: invoked count (i32 - for multishot tracking)
  ;; Total: 16 bytes

  ;; Capture continuation from current point to handler
  (func $capture_continuation (export "capture_continuation")
    (param $handler i32)
    (param $frames i32)
    (result i32)
    (local $cont i32)

    (local.set $cont (call $cont_alloc (i32.const 16)))

    (i32.store (local.get $cont) (global.get $TYPE_CONTINUATION))
    (i32.store (i32.add (local.get $cont) (i32.const 4)) (local.get $frames))
    (i32.store (i32.add (local.get $cont) (i32.const 8)) (local.get $handler))
    (i32.store (i32.add (local.get $cont) (i32.const 12)) (i32.const 0))

    (local.get $cont)
  )

  ;; Clone frames for multishot support
  (func $clone_frames (export "clone_frames")
    (param $frames i32)
    (result i32)
    (local $new_frames i32)
    (local $current i32)
    (local $new_frame i32)
    (local $last_new i32)
    (local $locals_count i32)
    (local $size i32)
    (local $i i32)

    (if (i32.eqz (local.get $frames))
      (then (return (i32.const 0)))
    )

    (local.set $current (local.get $frames))
    (local.set $new_frames (i32.const 0))
    (local.set $last_new (i32.const 0))

    (block $done
      (loop $clone
        (br_if $done (i32.eqz (local.get $current)))

        ;; Get locals count for this frame
        (local.set $locals_count
          (i32.load (i32.add (local.get $current) (i32.const 12))))

        ;; Calculate frame size
        (local.set $size
          (i32.add (i32.const 16) (i32.mul (local.get $locals_count) (i32.const 4))))

        ;; Allocate new frame
        (local.set $new_frame (call $cont_alloc (local.get $size)))

        ;; Copy entire frame
        (local.set $i (i32.const 0))
        (block $copy_done
          (loop $copy
            (br_if $copy_done (i32.ge_u (local.get $i) (local.get $size)))
            (i32.store8
              (i32.add (local.get $new_frame) (local.get $i))
              (i32.load8_u (i32.add (local.get $current) (local.get $i))))
            (local.set $i (i32.add (local.get $i) (i32.const 1)))
            (br $copy)
          )
        )

        ;; Clear next pointer in new frame (will be set below if needed)
        (i32.store (i32.add (local.get $new_frame) (i32.const 4)) (i32.const 0))

        ;; Link to previous cloned frame
        (if (i32.eqz (local.get $new_frames))
          (then (local.set $new_frames (local.get $new_frame)))
          (else
            (i32.store (i32.add (local.get $last_new) (i32.const 4)) (local.get $new_frame))
          )
        )
        (local.set $last_new (local.get $new_frame))

        ;; Move to next frame in original chain
        (local.set $current
          (i32.load (i32.add (local.get $current) (i32.const 4))))
        (br $clone)
      )
    )

    (local.get $new_frames)
  )

  ;; Get frames from continuation
  (func $continuation_get_frames (export "continuation_get_frames")
    (param $cont i32)
    (result i32)
    (i32.load (i32.add (local.get $cont) (i32.const 4)))
  )

  ;; Get handler from continuation
  (func $continuation_get_handler (export "continuation_get_handler")
    (param $cont i32)
    (result i32)
    (i32.load (i32.add (local.get $cont) (i32.const 8)))
  )

  ;; Increment invoked count and return previous value
  ;; Used to determine if we need to clone frames
  (func $continuation_mark_invoked (export "continuation_mark_invoked")
    (param $cont i32)
    (result i32)
    (local $count i32)
    (local.set $count (i32.load (i32.add (local.get $cont) (i32.const 12))))
    (i32.store (i32.add (local.get $cont) (i32.const 12))
      (i32.add (local.get $count) (i32.const 1)))
    (local.get $count)
  )

  ;; ============================================================
  ;; High-level Operations (used by compiled code)
  ;; ============================================================

  ;; Raise to a handler
  ;; This is typically called from CPS-transformed code
  ;; The actual continuation capture happens in generated code
  ;; This function finds the handler and validates the raise
  (func $raise_find_handler (export "raise_find_handler")
    (param $prompt i32)
    (result i32)
    (local $handler i32)

    (local.set $handler (call $find_handler (local.get $prompt)))

    (if (i32.eqz (local.get $handler))
      (then (unreachable))  ;; No matching handler - trap
    )

    (local.get $handler)
  )

  ;; Resume a continuation
  ;; Returns the frames to execute (cloned if needed)
  (func $resume_continuation (export "resume_continuation")
    (param $cont i32)
    (result i32)
    (local $invoked i32)
    (local $frames i32)

    ;; Check if already invoked
    (local.set $invoked (call $continuation_mark_invoked (local.get $cont)))

    ;; Get frames
    (local.set $frames (call $continuation_get_frames (local.get $cont)))

    ;; If already invoked, clone frames (multishot support)
    (if (i32.gt_u (local.get $invoked) (i32.const 0))
      (then
        (local.set $frames (call $clone_frames (local.get $frames)))
      )
    )

    (local.get $frames)
  )

  ;; ============================================================
  ;; Exports
  ;; ============================================================

  (export "TYPE_HANDLER" (global $TYPE_HANDLER))
  (export "TYPE_FRAME" (global $TYPE_FRAME))
  (export "TYPE_CONTINUATION" (global $TYPE_CONTINUATION))
)

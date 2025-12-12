# Continuation Runtime Integration Guide

This document describes how the continuation runtime (`continuations.wasm`) should be integrated with compiled Cantrip code, particularly for the self-hosted compiler.

## Overview

The continuation system implements **multishot delimited continuations** via a CPS (Continuation-Passing Style) transformation combined with runtime frame management. The key insight is that continuations are captured as a chain of frames (saved execution states), not as raw WASM stack segments.

## Runtime Exports

### Type Constants

- `TYPE_HANDLER` (10): Type tag for handler structs
- `TYPE_FRAME` (11): Type tag for frame structs
- `TYPE_CONTINUATION` (12): Type tag for continuation structs

### Handler Stack Operations

```wat
;; Push a handler onto the stack, returns handler pointer
(func $push_handler (param $prompt i32) (result i32))

;; Pop current handler, returns its prompt
(func $pop_handler (result i32))

;; Find handler matching prompt (0 = wildcard), returns handler or 0
(func $find_handler (param $prompt i32) (result i32))

;; Get current handler (top of stack)
(func $get_current_handler (result i32))

;; Find handler for raise, traps if not found
(func $raise_find_handler (param $prompt i32) (result i32))
```

### Frame Operations

```wat
;; Create frame with return point and locals count
(func $create_frame (param $return_point i32) (param $locals_count i32) (result i32))

;; Get/set locals in a frame
(func $frame_get_local (param $frame i32) (param $idx i32) (result i32))
(func $frame_set_local (param $frame i32) (param $idx i32) (param $value i32))

;; Get return point from frame
(func $frame_get_return_point (param $frame i32) (result i32))

;; Link frames into a chain
(func $frame_set_next (param $frame i32) (param $next i32))
(func $frame_get_next (param $frame i32) (result i32))
```

### Continuation Operations

```wat
;; Capture continuation from raise point to handler
(func $capture_continuation (param $handler i32) (param $frames i32) (result i32))

;; Clone frames for multishot support
(func $clone_frames (param $frames i32) (result i32))

;; Resume a continuation (clones if already invoked)
(func $resume_continuation (param $cont i32) (result i32))

;; Get frames/handler from continuation
(func $continuation_get_frames (param $cont i32) (result i32))
(func $continuation_get_handler (param $cont i32) (result i32))

;; Mark continuation as invoked (for multishot tracking)
(func $continuation_mark_invoked (param $cont i32) (result i32))
```

## Compilation Strategy: CPS Transformation

The self-hosted compiler should transform code containing `handle`/`raise` into CPS form.

### Source Form

```clojure
(handle [prompt]
  (handler-fn continuation value
    ;; handler body
    (resume continuation result))
  (body-expr))
```

### Transformed Form (Conceptual)

1. **Handler Installation**: Push handler before body
2. **Body CPS**: Transform body to pass continuation frames explicitly
3. **Raise Point**: Save current frame, capture continuation, jump to handler
4. **Resume**: Restore frames and continue execution

### CPS Function Signature

CPS-transformed functions have an additional parameter for the "continuation parameter" (current frame chain):

```wat
;; Original: (defn add [x i32, y i32] i32 (+ x y))
;; CPS form: takes frame chain, returns (result, frame-chain)
(func $add_cps (param $frames i32) (param $x i32) (param $y i32)
               (result i32 i32)
  ;; Simple expressions don't modify frames
  (i32.add (local.get $x) (local.get $y))
  (local.get $frames)
)
```

### Return Point Encoding

The `return_point` in frames identifies where to resume. This can be:

1. **Switch/br_table index**: Each continuation point gets an index
2. **Function + index**: Function reference + internal continuation point

Recommended approach for the self-hosted compiler:

```wat
;; Each function with potential continuations has a trampoline
(func $my_function_trampoline (param $frames i32) (param $return_point i32) (result i32)
  (block $cont_2
    (block $cont_1
      (block $cont_0
        (br_table $cont_0 $cont_1 $cont_2 (local.get $return_point))
      )
      ;; return_point 0: start of function
      ...
    )
    ;; return_point 1: after first potential raise
    ...
  )
  ;; return_point 2: after second potential raise
  ...
)
```

## Implementation Walkthrough

### 1. Installing a Handler

```cantrip
(handle [my-prompt]
  (fn [k v] (resume k (+ v 1)))
  (do-something))
```

Compiles to:

```wat
;; Push handler with prompt value
(local.set $handler (call $push_handler (local.get $my-prompt)))

;; Execute body (CPS-transformed)
(call $body_cps (local.get $frames))

;; Pop handler when done
(drop (call $pop_handler))
```

### 2. Raising to a Handler

```cantrip
(raise my-prompt some-value)
```

Compiles to:

```wat
;; Find matching handler
(local.set $handler (call $raise_find_handler (local.get $my-prompt)))

;; Save current execution state to frame
(local.set $frame (call $create_frame (i32.const 42) (i32.const 2)))  ;; return_point 42, 2 locals
(call $frame_set_local (local.get $frame) (i32.const 0) (local.get $local_a))
(call $frame_set_local (local.get $frame) (i32.const 1) (local.get $local_b))

;; Link to existing frames
(call $frame_set_next (local.get $frame) (local.get $current_frames))

;; Capture continuation
(local.set $continuation
  (call $capture_continuation (local.get $handler) (local.get $frame)))

;; Call handler function with continuation and raised value
(call $handler_fn (local.get $continuation) (local.get $some-value))
```

### 3. Resuming a Continuation

```cantrip
(resume k result-value)
```

Compiles to:

```wat
;; Get frames (cloned if multishot)
(local.set $frames (call $resume_continuation (local.get $k)))

;; Get first frame's return point
(local.set $return_point (call $frame_get_return_point (local.get $frames)))

;; Restore locals from frame
(local.set $local_a (call $frame_get_local (local.get $frames) (i32.const 0)))
(local.set $local_b (call $frame_get_local (local.get $frames) (i32.const 1)))

;; Move to next frame in chain
(local.set $frames (call $frame_get_next (local.get $frames)))

;; Jump to return point via trampoline
;; The result-value becomes the "return value" of the raise expression
(call $function_trampoline (local.get $frames) (local.get $return_point) (local.get $result-value))
```

## Multishot Behavior

Continuations are multishot by default:

1. **First resume**: Uses original frames directly
2. **Subsequent resumes**: Automatically clones frames via `clone_frames`

The `continuation_mark_invoked` function tracks invocation count:
- Returns 0 on first call (use original frames)
- Returns >0 on subsequent calls (clone frames)

## Memory Layout Reference

### Handler (16 bytes)
| Offset | Field | Type | Description |
|--------|-------|------|-------------|
| 0 | type | i32 | TYPE_HANDLER (10) |
| 4 | prompt | i32 | Prompt value (0 = wildcard) |
| 8 | parent | i32 | Pointer to parent handler |
| 12 | frame_ptr | i32 | Saved frame pointer (unused currently) |

### Frame (16 + n*4 bytes)
| Offset | Field | Type | Description |
|--------|-------|------|-------------|
| 0 | type | i32 | TYPE_FRAME (11) |
| 4 | next | i32 | Pointer to next frame |
| 8 | return_point | i32 | Where to resume |
| 12 | locals_count | i32 | Number of locals |
| 16+ | locals | i32[] | Saved local values |

### Continuation (16 bytes)
| Offset | Field | Type | Description |
|--------|-------|------|-------------|
| 0 | type | i32 | TYPE_CONTINUATION (12) |
| 4 | frames | i32 | Pointer to frame chain |
| 8 | handler | i32 | Target handler |
| 12 | invoked | i32 | Invocation count |

## Testing Continuations

See `tests/harness/run-continuation-tests.js` for comprehensive tests of:
- Handler stack push/pop/find
- Wildcard handlers (prompt = 0)
- Frame creation and local storage
- Frame chain linking
- Continuation capture and resume
- Multishot behavior (automatic cloning)

## Future Considerations

1. **i31ref optimization**: Small integers could use wasmgc i31ref instead of heap allocation
2. **Continuation serialization**: Could enable persistent continuations
3. **Tail call optimization**: TCO could reduce frame chain depth
4. **Direct stack access**: Future WASM proposals might enable more efficient capture

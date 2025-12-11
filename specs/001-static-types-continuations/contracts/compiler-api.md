# Cantrip Compiler API Contract

**Version**: 1.0.0 | **Date**: 2025-12-11

## Overview

This document defines the programmatic interface for the Cantrip compiler, including parsing, type checking, and code generation.

## Core Functions

### `parse`

Parse a string into an AST expression.

```cantrip
(parse source string) → Expr | ParseError
```

**Parameters**:
- `source`: String containing Cantrip source code

**Returns**:
- On success: AST expression (list, symbol, literal, etc.)
- On failure: ParseError with location information

**Example**:
```cantrip
(parse "(+ 1 2)")
;; → (list (symbol "+") (literal 1 i32) (literal 2 i32))

(parse "(+ 1")
;; → ParseError { line: 1, column: 5, message: "unexpected end of input" }
```

---

### `compile`

Compile an expression to an executable closure.

```cantrip
(compile expr Expr) → Closure | CompileError
```

**Parameters**:
- `expr`: AST expression (typically from `parse` or quoted form)

**Returns**:
- On success: Callable closure reference
- On failure: CompileError with location and type information

**Example**:
```cantrip
(compile '(fn [x i32, y i32] (+ x y)))
;; → Closure { func: <funcref>, env: {} }

(def add (compile '(fn [x i32, y i32] (+ x y))))
(add 1 2)
;; → 3
```

---

### `box`

Wrap a typed value in the universal `any` container.

```cantrip
(box value T) → any
```

**Parameters**:
- `value`: Any Cantrip value

**Returns**:
- BoxedValue containing the value and its type tag

**Example**:
```cantrip
(box 42)      ;; → BoxedValue { tag: i32, value: 42 }
(box "hello") ;; → BoxedValue { tag: string, value: "hello" }
```

---

### `unbox`

Extract a typed value from an `any` container.

```cantrip
(unbox type any) → T | TRAP
```

**Parameters**:
- `type`: Expected type (compile-time type annotation)
- `any`: BoxedValue to unwrap

**Returns**:
- On success: Unwrapped value of specified type
- On failure: WASM trap (unrecoverable)

**Example**:
```cantrip
(unbox i32 (box 42))    ;; → 42
(unbox string (box 42)) ;; → TRAP: type mismatch
```

---

### `type-of`

Get the runtime type tag of a boxed value.

```cantrip
(type-of value any) → TypeTag
```

**Parameters**:
- `value`: BoxedValue to inspect

**Returns**:
- Type tag (i32) identifying the boxed type

**Example**:
```cantrip
(type-of (box 42))      ;; → TYPE_I32
(type-of (box "hello")) ;; → TYPE_STRING

(= (type-of x) TYPE_I32) ;; Check before unboxing
```

---

## Continuation API

### `handler`

Establish a continuation delimiter.

```cantrip
(handler prompt body filter?)
```

**Parameters**:
- `prompt`: PromptVariable for handler identification
- `body`: Expression to evaluate within handler scope
- `filter`: (optional) PromptVariable to match, or `:any` for wildcard

**Returns**:
- Result of body if no raise occurs
- Result of handler clause if raise occurs

**Example**:
```cantrip
(def p (prompt))
(handler p
  (do
    (raise p 42)
    "unreached")
  (fn [k v]
    (+ v 1)))
;; → 43
```

---

### `raise`

Transfer control to matching handler, capturing continuation.

```cantrip
(raise prompt value) → T
```

**Parameters**:
- `prompt`: PromptVariable identifying target handler
- `value`: Value to pass to handler

**Returns**:
- Value provided when continuation is resumed

**Behavior**:
1. Search stack for handler matching `prompt`
2. Capture continuation from raise point to handler
3. Invoke handler with `(continuation, value)`
4. If no handler found: WASM trap

---

### `resume`

Invoke a captured continuation.

```cantrip
(resume continuation value) → T
```

**Parameters**:
- `continuation`: Previously captured continuation
- `value`: Value to return at raise point

**Returns**:
- Result of resumed computation

**Example**:
```cantrip
(handler p
  (+ 1 (raise p 10))
  (fn [k v]
    (+ (resume k 5) (resume k 6))))
;; → (1+5) + (1+6) = 13
```

---

### `rethrow`

Decline handling and propagate to next handler.

```cantrip
(rethrow continuation value) → never
```

**Parameters**:
- `continuation`: Continuation from current handler
- `value`: Value to pass to next handler

**Behavior**:
- Does not return; transfers to next matching handler
- If no next handler: WASM trap

---

## Type Definition API

### `deftype`

Define a new struct type.

```cantrip
(deftype name [field type, ...])
```

**Parameters**:
- `name`: Symbol for type name
- `fields`: Vector of field name/type pairs

**Example**:
```cantrip
(deftype Point [x f64, y f64])

(deftype Cons [head any, tail (ref null Cons)])
```

---

## Error Types

### ParseError

```json
{
  "kind": "parse-error",
  "line": 1,
  "column": 5,
  "message": "unexpected end of input",
  "source": "(+ 1"
}
```

### CompileError

```json
{
  "kind": "compile-error",
  "line": 2,
  "column": 10,
  "message": "type mismatch: expected i32, got f64",
  "expected": "i32",
  "actual": "f64"
}
```

---

## Built-in Type Tags

```cantrip
TYPE_I32      ;; i32 primitive
TYPE_I64      ;; i64 primitive
TYPE_F32      ;; f32 primitive
TYPE_F64      ;; f64 primitive
TYPE_STRING   ;; string type
TYPE_SYMBOL   ;; symbol type
TYPE_LIST     ;; cons cell / list
TYPE_VECTOR   ;; vector / array
TYPE_CLOSURE  ;; closure type
TYPE_CONT     ;; continuation
```

---

## Bootstrap Compiler Interface (Stage 0)

The bootstrap compiler operates differently from the self-hosted compiler, using linear memory for I/O.

### Memory Layout

```
0x0000 - 0x0FFF: Input buffer (4KB, source code)
0x1000 - 0x1FFF: Output buffer (4KB, WAT output)
0x2000+:         Heap (IR nodes, symbol table)
```

### Exported Functions

#### `compile`

Main entry point for bootstrap compilation.

```wat
(func (export "compile") (param $input_len i32) (result i32))
```

**Parameters**:
- `$input_len`: Length of source code in input buffer (bytes)

**Returns**:
- Length of WAT output in output buffer (bytes)
- `0` on error (error message in output buffer)

**Usage (from host)**:
```javascript
// Write source to input buffer
const source = "(defn add [x i32, y i32] (+ x y))";
const input = new Uint8Array(memory.buffer, 0x0000, 4096);
new TextEncoder().encode(source).forEach((b, i) => input[i] = b);

// Call compile
const outputLen = instance.exports.compile(source.length);

// Read WAT from output buffer
const output = new Uint8Array(memory.buffer, 0x1000, outputLen);
const wat = new TextDecoder().decode(output);
```

#### `get_error`

Get error message after failed compilation.

```wat
(func (export "get_error") (result i32 i32))
```

**Returns**:
- Offset of error message in memory
- Length of error message

### Bootstrap Feature Support

| Feature | Stage 0 | Stage 1+ |
|---------|---------|----------|
| `defn` | ✅ | ✅ |
| `deftype` | ✅ | ✅ |
| `let` | ✅ | ✅ |
| `if` | ✅ | ✅ |
| Arithmetic | ✅ i32 only | ✅ all types |
| Comparison | ✅ i32 only | ✅ all types |
| `handler`/`raise` | ❌ | ✅ |
| `compile` | ❌ | ✅ |
| `any` type | ❌ | ✅ |
| Quasiquote | ❌ | ✅ |
| Closures | ❌ | ✅ |

### WAT Output Format

Bootstrap compiler outputs human-readable WAT:

```wat
(module
  ;; Type definitions
  (type $add (func (param i32 i32) (result i32)))

  ;; Function definitions
  (func $add (type $add) (param $x i32) (param $y i32) (result i32)
    (i32.add (local.get $x) (local.get $y)))

  ;; Exports
  (export "add" (func $add)))
```

# Data Model: Static Type System and Continuation Mechanism

**Branch**: `001-static-types-continuations` | **Date**: 2025-12-11

## Core Entities

### Type

Represents a static type in the Cantrip type system.

```
Type
├── kind: TypeKind (primitive | struct | ref | func | any)
├── name: Symbol (for user-defined types)
├── wasm_type: WasmType (corresponding WASM type)
└── fields: List<Field> (for struct types)

TypeKind = primitive | struct | ref | func | any

Field
├── name: Symbol
├── type: Type
└── mutable: bool
```

**Primitive Types** (map directly to WASM):
- `i32`, `i64`, `f32`, `f64` - numeric types
- `v128` - SIMD vector
- `funcref`, `externref` - reference types

**Special Types**:
- `any` - universal box type for dynamic values
- `(ref T)` - nullable reference to struct T
- `(ref null T)` - explicitly nullable reference

**Validation Rules**:
- All variables must have a resolvable type at compile time
- Function boundaries require explicit type annotations
- Type names must be unique within a module

---

### AST (Abstract Syntax Tree)

Represents parsed Cantrip code as data structures.

```
Expr
├── Literal
│   ├── value: i32 | i64 | f32 | f64 | string
│   └── type: Type
├── Symbol
│   └── name: string
├── List (cons cells)
│   ├── head: Expr
│   └── tail: List | nil
├── Vector
│   └── elements: Array<Expr>
├── Quote
│   └── form: Expr
├── Quasiquote
│   └── form: Expr
├── Unquote
│   └── form: Expr
└── UnquoteSplice
    └── form: Expr
```

**Reader Transformations**:
- `'x` → `(quote x)`
- `` `x `` → `(quasiquote x)`
- `~x` → `(unquote x)`
- `~@x` → `(unquote-splicing x)`

---

### Closure

Represents a function with captured environment.

```
Closure
├── func: funcref (WASM function reference)
├── env_type: Type (struct type for captured variables)
└── env: ref (reference to captured environment struct)

;; Example: closure capturing x:i32, y:f64
ClosureEnv_xy
├── x: i32
└── y: f64
```

**Lifecycle**:
1. Created when function definition closes over variables
2. Environment allocated as wasmgc struct
3. Invocation: extract funcref, pass env fields as arguments
4. GC-managed: collected when no references remain

---

### Handler

Establishes a continuation delimiter.

```
Handler
├── prompt: PromptVariable (identity-based matching)
├── filter: PromptVariable | wildcard (what to catch)
├── body: Closure (handler code)
└── on_raise: (continuation, value) → result
```

**Stack Representation**:
- Handlers form a linked list on the stack
- Each handler knows its parent handler
- `raise` traverses this list to find matching handler

---

### Continuation

Captured execution state from raise point to handler.

```
Continuation
├── stack_segment: ref (wasmgc-managed stack copy)
├── resume_point: funcref (where to resume)
├── prompt: PromptVariable (originating handler)
└── invocation_count: i32 (for debugging)
```

**Semantics**:
- Multishot: can be invoked multiple times
- Each invocation gets independent copy of stack segment
- GC-managed: collected when unreachable

**State Transitions**:
```
[not captured] --raise--> [captured] --invoke--> [resumed]
                              |
                              +--invoke--> [resumed] (multishot)
```

---

### PromptVariable

Runtime value identifying a handler.

```
PromptVariable
├── id: i32 (unique instance identifier)
└── name: Symbol (for debugging)
```

**Matching Rules**:
- Match by identity (pointer equality), not value
- Wildcard handler matches any prompt
- First matching handler on stack wins

---

### BoxedValue (any type)

Universal container for dynamic typing.

```
BoxedValue
├── type_tag: i32 (wasmgc struct type index)
└── payload: ref (reference to actual value struct)

;; Boxed i32
BoxedI32
└── value: i32

;; Boxed f64
BoxedF64
└── value: f64

;; Boxed struct
BoxedStruct
└── value: ref (reference to user struct)
```

**Operations**:
- `(box value)` → BoxedValue (wraps value with type tag)
- `(unbox type value)` → typed value (extracts, traps on mismatch)
- `(type-of value)` → type_tag (returns type tag for comparison)

---

## Relationships

```
Module
├── types: Map<Symbol, Type>
├── functions: Map<Symbol, Closure>
└── exports: List<Symbol>

Compilation
├── source: string | Expr (quoted form)
├── types: TypeEnvironment
└── result: Closure

TypeEnvironment
├── bindings: Map<Symbol, Type>
├── parent: TypeEnvironment? (lexical scope)
└── struct_defs: Map<Symbol, Type>
```

---

## WASM Type Mappings

| Cantrip Type | WASM Type | Notes |
|--------------|-----------|-------|
| `i32` | `i32` | Direct mapping |
| `i64` | `i64` | Direct mapping |
| `f32` | `f32` | Direct mapping |
| `f64` | `f64` | Direct mapping |
| `v128` | `v128` | SIMD vector |
| `(ref T)` | `(ref $T)` | wasmgc struct reference |
| `(ref null T)` | `(ref null $T)` | Nullable reference |
| `any` | `(ref $value)` | Root value type reference |
| `funcref` | `funcref` | Function reference |
| `(fn [params] ret)` | `(func (param ...) (result ...))` | Function type |
| `string` | `(ref $string)` | UTF-8 byte array struct |
| `symbol` | `(ref $symbol)` | Interned string struct |
| `list` | `(ref null $cons)` | Cons cell struct (nullable for nil) |
| `vector` | `(ref $vector)` | Array struct |

---

## WasmGC Struct Definitions

Core type hierarchy using wasmgc subtyping:

```wat
;; Root type for all Cantrip values (enables ref.test/ref.cast)
(type $value (sub (struct)))

;; Cons cell (list node)
(type $cons (sub $value (struct
  (field $car (ref null $value))    ;; Head value (any value)
  (field $cdr (ref null $cons))     ;; Tail (nullable for nil termination)
)))

;; Symbol (interned string with unique ID)
(type $symbol (sub $value (struct
  (field $id i32)                   ;; Unique ID for O(1) comparison
  (field $name (ref $string))       ;; String content for display
)))

;; String (UTF-8 encoded)
(type $string (struct
  (field $len i32)
  (field $data (ref $bytes))
))
(type $bytes (array (mut i8)))

;; Vector (fixed-size array of values)
(type $vector (sub $value (struct
  (field $data (ref $value-array))
)))
(type $value-array (array (ref null $value)))

;; Boxed primitives (for storing in `any` containers)
(type $boxed-i32 (sub $value (struct (field $value i32))))
(type $boxed-i64 (sub $value (struct (field $value i64))))
(type $boxed-f32 (sub $value (struct (field $value f32))))
(type $boxed-f64 (sub $value (struct (field $value f64))))

;; Closure (function + captured environment)
(type $closure-env (struct))  ;; Base type, specialized per closure

(type $closure (sub $value (struct
  (field $code funcref)                    ;; Function reference
  (field $env (ref null $closure-env))     ;; Captured environment
)))

;; Continuation frame (for CPS-based continuations)
(type $frame (struct
  (field $next (ref null $frame))          ;; Parent frame (spaghetti stack)
  (field $return-point i32)                ;; Dispatch index for resume
  (field $locals (ref $value-array))       ;; Saved local variables
))

;; Handler (continuation delimiter)
(type $handler (struct
  (field $prompt (ref $value))             ;; Prompt identity
  (field $code funcref)                    ;; Handler function
  (field $parent (ref null $handler))      ;; Enclosing handler
  (field $frame (ref null $frame))         ;; Stack frame at handler point
))

;; Reified continuation
(type $continuation (sub $value (struct
  (field $frames (ref null $frame))        ;; Captured stack slice
  (field $handler (ref $handler))          ;; Target handler
  (field $invoked i32)                     ;; Multishot tracking flag
)))
```

**Type Operations**:

| Operation | WAT Instruction | Example |
|-----------|-----------------|---------|
| Allocate | `struct.new` | `(struct.new $cons car cdr)` |
| Read field | `struct.get` | `(struct.get $cons $car ref)` |
| Write field | `struct.set` | `(struct.set $cons $car ref val)` |
| Type test | `ref.test` | `(ref.test (ref $symbol) val)` |
| Type cast | `ref.cast` | `(ref.cast (ref $symbol) val)` |
| Null test | `ref.is_null` | `(ref.is_null ref)` |
| Create null | `ref.null` | `(ref.null $cons)` |

**Optimization: i31 for Small Integers**:

```wat
;; Box 31-bit integer without heap allocation
(ref.i31 (i32.const 42))

;; Unbox as signed/unsigned
(i31.get_s <i31ref>)
(i31.get_u <i31ref>)
```

Use i31 for type tags, symbol IDs, and small integer values to avoid allocation overhead.

---

## Invariants

1. **Type Safety**: All expressions have known types at compile time
2. **Handler Ordering**: Handlers are searched innermost-first
3. **Continuation Validity**: Continuations remain valid as long as reachable
4. **Multishot Guarantee**: Any continuation can be invoked any number of times
5. **Box Consistency**: `(unbox T (box x))` returns x if x has type T
6. **Type Tag Uniqueness**: Each type has a unique type tag

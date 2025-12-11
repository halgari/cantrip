# Research: Static Type System and Continuation Mechanism

**Branch**: `001-static-types-continuations` | **Date**: 2025-12-11

## Research Questions

### 1. Bootstrap Implementation Strategy

**Question**: How should the Cantrip compiler be bootstrapped without using external languages like Rust, JavaScript, etc.?

**Decision**: Hand-written WAT (WASM text format) with staged bootstrap

**Rationale**:
- WAT is human-readable and can be written directly without tooling
- `wat2wasm` (from WABT toolkit) converts WAT to WASM binary—this is a build tool, not a language dependency
- Keeps the project pure WASM from the ground up
- Demonstrates that Cantrip is truly self-contained
- Staged approach keeps each layer simple and verifiable

**Bootstrap Stages**:

**Stage 0 (Seed)**:
- Hand-written WAT, absolute minimum
- Simple memory allocator (bump allocator)
- Cons cells, symbols, basic data structures
- Minimal S-expression reader (parentheses, symbols, numbers)
- WAT text output (not binary) for human verification
- Goal: Parse and compile Stage 1 Cantrip source

**Stage 1 (Minimal Compiler)**:
- Written in Cantrip, compiled by Stage 0
- Full S-expression parser with all syntax
- Type checker for core types (i32, i64, f32, f64)
- Complete WAT code generator
- Goal: Compile Stage 2 (full Cantrip compiler)

**Stage 2 (Self-Hosted)**:
- Full Cantrip compiler written in Cantrip
- Compiled by Stage 1, then can compile itself
- This is the "production" compiler
- Stage 0 and Stage 1 become historical artifacts

**Alternatives Considered**:
- **Rust bootstrap**: Rejected per user requirement (no external languages)
- **JavaScript bootstrap**: Rejected per user requirement
- **Direct binary writing**: Too error-prone without tooling

---

### 2. WasmGC Struct Patterns

**Question**: How should core data types (cons cells, symbols, closures, `any`) be represented using wasmgc?

**Decision**: Use wasmgc structs with subtyping hierarchy rooted at `$value`

**Rationale**:
- WasmGC provides typed heap allocation with automatic garbage collection
- Subtyping enables `ref.test`/`ref.cast` for runtime type checking
- Struct field access is efficient (VM-optimized)
- Aligns with constitution requirement for wasmgc-managed memory

**Core Type Definitions**:

```wat
;; Root type for all Cantrip values
(type $value (sub (struct)))

;; Cons cell (list node)
(type $cons (sub $value (struct
  (field $car (ref null $value))    ;; Head value
  (field $cdr (ref null $cons))     ;; Tail (nullable for nil)
)))

;; Symbol (interned string)
(type $symbol (sub $value (struct
  (field $id i32)                   ;; Unique ID for fast comparison
  (field $name (ref $string))       ;; String content
)))

;; String type
(type $string (struct
  (field $len i32)
  (field $data (ref $bytes))
))
(type $bytes (array (mut i8)))

;; Vector (fixed-size array)
(type $vector (sub $value (struct
  (field $data (ref $value-array))
)))
(type $value-array (array (ref null $value)))

;; Boxed primitives for `any` type
(type $boxed-i32 (sub $value (struct (field $value i32))))
(type $boxed-i64 (sub $value (struct (field $value i64))))
(type $boxed-f32 (sub $value (struct (field $value f32))))
(type $boxed-f64 (sub $value (struct (field $value f64))))
```

**Key Instructions**:

| Operation | WAT Instruction |
|-----------|-----------------|
| Allocate struct | `(struct.new $type <values...>)` |
| Read field | `(struct.get $type $field <ref>)` |
| Write field | `(struct.set $type $field <ref> <value>)` |
| Type test | `(ref.test (ref $type) <ref>)` |
| Type cast | `(ref.cast (ref $type) <ref>)` |
| Null check | `(ref.is_null <ref>)` |

**Optimization: i31 for Small Integers**:

```wat
(ref.i31 (i32.const 42))      ;; Box without allocation
(i31.get_s <i31ref>)          ;; Unbox as signed
```

**Alternatives Considered**:
- **Linear memory + manual GC**: Complex, error-prone, can't store funcrefs in heap
- **Tagged union with manual tags**: Less integration with wasmgc type system

---

### 3. Continuation Implementation Strategy

**Question**: How should multishot delimited continuations be implemented in WASM?

**Decision**: CPS transformation with spaghetti stack (copy-on-invoke)

**Rationale**:
1. Works with current stable wasmgc (no dependency on WasmFX proposal)
2. True multishot support via frame cloning
3. Copy-on-invoke minimizes overhead for common case (continuation invoked once)
4. Spaghetti stack enables frame sharing between continuations

**Why Not WasmFX**:
- WasmFX stack-switching is not yet standardized
- WasmFX currently supports only one-shot continuations
- Multishot support proposed but not implemented

**Frame Representation**:

```wat
;; Continuation frame (one per suspension point)
(type $frame (struct
  (field $next (ref null $frame))           ;; Parent frame
  (field $return-point i32)                 ;; Which continuation to resume
  (field $locals (ref $value-array))        ;; Saved local variables
))

;; Handler frame
(type $handler (struct
  (field $prompt (ref $value))              ;; Prompt identity (any value)
  (field $code (ref $handler-fn))           ;; Handler function
  (field $parent (ref null $handler))       ;; Enclosing handler
  (field $frame (ref null $frame))          ;; Stack frame at handler point
))

;; Reified continuation
(type $continuation (struct
  (field $frames (ref null $frame))         ;; Captured stack slice
  (field $handler (ref $handler))           ;; Target handler
  (field $invoked i32)                      ;; Flag for multishot tracking
))
```

**Raise/Resume Semantics**:

1. **Raise**: Walk handler stack, find matching prompt (via `ref.eq`), capture frames, invoke handler
2. **First resume**: Restore frames directly (no copy), mark continuation as "used"
3. **Subsequent resumes**: Clone entire frame chain, then restore

**Alternatives Considered**:
- **WasmFX stack-switching**: Not standardized, one-shot only
- **Pure trampolining**: No frame capture, can't implement multishot
- **Copy-on-capture**: Wastes work if continuation never invoked multiple times

---

### 4. S-Expression to WAT Compilation

**Question**: How should Cantrip s-expressions be compiled to WAT?

**Decision**: Generate folded WAT form with consistent pretty-printing

**Rationale**:
- Folded form directly mirrors s-expression structure
- Both folded and stack-based forms compile to identical bytecode
- Folded form is more readable for debugging

**Transformation Examples**:

| Cantrip | WAT (Folded) |
|---------|--------------|
| `(+ 1 2)` | `(i32.add (i32.const 1) (i32.const 2))` |
| `(* (+ 1 2) 3)` | `(i32.mul (i32.add (i32.const 1) (i32.const 2)) (i32.const 3))` |
| `x` (local var) | `(local.get $x)` |
| `(f a b)` | `(call $f <compile a> <compile b>)` |

**Let Binding Compilation**:

All locals must be declared at function start (WASM requirement):

```cantrip
(let [x 5
      y (+ x 3)]
  (* x y))
```

Compiles to:

```wat
(func $example (result i32)
  (local $x i32)
  (local $y i32)

  (local.set $x (i32.const 5))
  (local.set $y (i32.add (local.get $x) (i32.const 3)))

  (i32.mul (local.get $x) (local.get $y)))
```

**Closure Compilation**:

1. Analyze captured variables
2. Generate closure env struct type
3. Generate implementation function (env as first param)
4. Generate constructor that allocates struct

```wat
(type $env_0 (struct (field $x i32)))

(func $lambda_0 (param $env (ref $env_0)) (param $y i32) (result i32)
  (i32.add
    (struct.get $env_0 $x (local.get $env))
    (local.get $y)))
```

**Type-Polymorphic Operators**:

| Cantrip | i32 | i64 | f32 | f64 |
|---------|-----|-----|-----|-----|
| `+` | `i32.add` | `i64.add` | `f32.add` | `f64.add` |
| `-` | `i32.sub` | `i64.sub` | `f32.sub` | `f64.sub` |
| `*` | `i32.mul` | `i64.mul` | `f32.mul` | `f64.mul` |
| `/` | `i32.div_s` | `i64.div_s` | `f32.div` | `f64.div` |
| `<` | `i32.lt_s` | `i64.lt_s` | `f32.lt` | `f64.lt` |

---

### 5. Type Tag Representation for `any` Type

**Question**: How should runtime type tags be represented for the `type-of` function?

**Decision**: Use wasmgc struct type indices as type tags

**Rationale**:
- wasmgc already assigns unique indices to each struct type
- These indices are available at runtime via `ref.test` and `ref.cast`
- No need for separate type tag allocation or management
- Efficient comparison (integer equality)

**Implementation**:
- `(type-of x)` returns the wasmgc type index of x's concrete type
- Primitive types (i32, i64, etc.) are boxed in singleton structs for uniformity
- Type tags are comparable with `=` (integer equality)

**Alternatives Considered**:
- **String type names**: Flexible but slow comparison, allocation overhead
- **Manually assigned integer tags**: Requires central registry, fragile

---

### 6. Closure Representation

**Question**: How should closures be represented in WASM?

**Decision**: wasmgc struct with funcref + environment fields (monomorphized)

**Rationale**:
- wasmgc structs provide GC-managed storage
- funcref holds the code pointer
- Additional struct fields hold captured variables
- Each closure type gets a unique struct type (preserves type safety)

**Structure**:

```wat
;; Generic closure signature
(type $closure-sig (func (param (ref $closure-env)) (result (ref null $value))))

;; Closure struct
(type $closure (sub $value (struct
  (field $code (ref $closure-sig))      ;; Function reference
  (field $env (ref null $closure-env))  ;; Captured environment
)))
```

**Invocation**:
1. Load funcref from closure struct
2. Load env from closure struct
3. Call via `call_ref` with env as first argument

**Alternatives Considered**:
- **Single closure struct with array of `any`**: Uniform but loses type safety
- **Defunctionalization**: Good for whole-program optimization, complex for runtime codegen

---

### 7. Stage 0 Memory Management

**Question**: How should Stage 0 manage memory before wasmgc is available?

**Decision**: Simple bump allocator in linear memory

**Rationale**:
- Bump allocation is trivial to implement in WAT
- No garbage collection needed for bootstrap (short-lived)
- Stage 0 only needs to run long enough to compile Stage 1

**Implementation**:

```wat
(memory 1)  ;; 64KB initial

;; Memory layout:
;; 0x0000 - 0x0FFF: Input buffer (source code)
;; 0x1000 - 0x1FFF: Output buffer (WAT)
;; 0x2000+: Heap for IR nodes

(global $heap_ptr (mut i32) (i32.const 0x2000))

(func $alloc (param $size i32) (result i32)
  (local $ptr i32)
  (local.set $ptr (global.get $heap_ptr))
  (global.set $heap_ptr (i32.add (global.get $heap_ptr) (local.get $size)))
  (local.get $ptr))
```

---

### 8. Stage 0 Parser Design

**Question**: What is the minimal parser needed for Stage 0?

**Decision**: Character-by-character reader with recursive descent

**Supported Syntax in Stage 0**:
- `(...)` - lists
- `[...]` - vectors
- `symbol` - alphanumeric + limited punctuation
- `123` - integers (i32)
- `"string"` - strings (basic escapes)
- `;` - line comments

**Deferred to Stage 1**:
- `'x` - quote shorthand
- `` `x `` - quasiquote
- `~x`, `~@x` - unquote, splice
- Floating point literals

---

## Summary of Decisions

| Question | Decision | Impact |
|----------|----------|--------|
| Bootstrap language | Hand-written WAT (staged) | Pure WASM project |
| Data structures | wasmgc structs with subtyping | Type-safe, GC-managed |
| Continuations | CPS + spaghetti stack | True multishot support |
| WAT output | Folded form | Readable, matches s-expr |
| Type tags | wasmgc struct indices | Efficient runtime checking |
| Closures | Monomorphized structs | Type-safe, GC-managed |
| Stage 0 memory | Bump allocator | Simple bootstrap |
| Stage 0 parser | Recursive descent | Easy to implement |

## Bootstrap Milestones

1. **M0**: Stage 0 WAT compiles with `wat2wasm` and runs
2. **M1**: Stage 0 can parse `(+ 1 2)` and emit valid WAT
3. **M2**: Stage 0 can compile a simple Cantrip function
4. **M3**: Stage 0 compiles Stage 1 successfully
5. **M4**: Stage 1 can compile itself (self-hosting achieved)
6. **M5**: Stage 2 (full compiler) passes all tests

## Sources

### WasmGC
- [WebAssembly GC Overview](https://github.com/WebAssembly/gc/blob/main/proposals/gc/Overview.md)
- [V8 WasmGC Porting Guide](https://v8.dev/blog/wasm-gc-porting)
- [WasmGC Types Reference](https://webassembly.github.io/gc/core/syntax/types.html)

### Continuations
- [WasmFX Typed Continuations](https://wasmfx.dev/specs/explainer/)
- [CPS in Hoot Scheme](https://wingolog.org/archives/2024/05/27/cps-in-hoot)
- [Wasm/k: Delimited Continuations for WebAssembly](https://dl.acm.org/doi/10.1145/3426422.3426978)
- [OCaml Multicont Library](https://github.com/dhil/ocaml-multicont)

### WAT Compilation
- [MDN WebAssembly Text Format](https://developer.mozilla.org/en-US/docs/WebAssembly/Guides/Understanding_the_text_format)
- [WebAssembly Text Code Samples](https://eli.thegreenplace.net/2023/webassembly-text-code-samples/)

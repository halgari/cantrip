# Cantrip Quickstart Guide

**Branch**: `001-static-types-continuations` | **Date**: 2025-12-11

## What is Cantrip?

Cantrip is a statically-typed Lisp that compiles to WebAssembly. It's designed as a **substrate** for building other language runtimes, providing:

- **Static Types**: All types resolved at compile time → valid WASM output
- **Dynamic Support**: Built-in `any` type for implementing dynamic languages
- **Continuations**: Multishot delimited continuations for control flow abstraction
- **Homoiconicity**: Code as data; runtime code generation

## Basic Syntax

Cantrip uses Clojure-style conventions:

```cantrip
;; Function calls use ()
(+ 1 2)           ;; → 3
(print "hello")   ;; prints: hello

;; Parameter lists and bindings use []
(fn [x i32, y i32] (+ x y))

;; Let bindings
(let [x 10
      y 20]
  (+ x y))        ;; → 30
```

## Type System

### Primitive Types

```cantrip
;; Numeric types (direct WASM mapping)
(def a i32 42)
(def b i64 9999999999)
(def c f32 3.14)
(def d f64 3.141592653589793)

;; Type annotations at function boundaries
(fn [x i32, y i32] i32
  (+ x y))
```

### User-Defined Types

```cantrip
;; Define a struct
(deftype Point [x f64, y f64])

;; Create instance
(def p (Point 1.0 2.0))

;; Access fields
(. p x)  ;; → 1.0
(. p y)  ;; → 2.0
```

### Recursive Types

```cantrip
;; Self-referential types work naturally
(deftype Cons [head any, tail (ref null Cons)])

(def list (Cons 1 (Cons 2 (Cons 3 nil))))
```

## Dynamic Typing with `any`

The `any` type enables dynamic language implementation:

```cantrip
;; Box any value
(def x (box 42))
(def y (box "hello"))

;; Check type before unboxing
(if (= (type-of x) TYPE_I32)
  (unbox i32 x)
  0)

;; Type mismatch = WASM trap
(unbox string x)  ;; TRAP!
```

## Continuations

### Basic Handler/Raise

```cantrip
;; Create a prompt
(def p (prompt))

;; Establish handler and raise to it
(handler p
  (+ 1 (raise p 10))  ;; raise captures continuation
  (fn [k v]
    (resume k (+ v 5))))  ;; resume with modified value

;; Result: (+ 1 15) = 16
```

### Exception-Style Error Handling

```cantrip
(def error-prompt (prompt))

(defn try-catch [body handler]
  (handler error-prompt
    (body)
    (fn [k err]
      (handler err))))

(defn throw [err]
  (raise error-prompt err))

;; Usage
(try-catch
  (fn []
    (throw "something went wrong")
    "unreached")
  (fn [err]
    (print err)
    "recovered"))
```

### Generator Pattern

```cantrip
(def yield-prompt (prompt))

(defn yield [v]
  (raise yield-prompt v))

(defn make-generator [body]
  (let [k (ref nil)]
    (fn []
      (if (nil? @k)
        (handler yield-prompt
          (do (body) :done)
          (fn [next-k v]
            (set! k next-k)
            v))
        (handler yield-prompt
          (resume @k nil)
          (fn [next-k v]
            (set! k next-k)
            v))))))

;; Usage
(def count-gen
  (make-generator
    (fn []
      (yield 1)
      (yield 2)
      (yield 3))))

(count-gen)  ;; → 1
(count-gen)  ;; → 2
(count-gen)  ;; → 3
(count-gen)  ;; → :done
```

## Runtime Code Generation

Cantrip is homoiconic—code can be manipulated as data:

```cantrip
;; Quote prevents evaluation
'(+ 1 2)  ;; → list: (+ 1 2)

;; Compile quoted form to executable
(def add (compile '(fn [x i32, y i32] (+ x y))))
(add 3 4)  ;; → 7

;; Quasiquote for templates
(defn make-adder [n]
  (compile `(fn [x i32] (+ x ~n))))

(def add-10 (make-adder 10))
(add-10 5)  ;; → 15

;; Splice for lists
(defn make-sum [nums]
  (compile `(+ ~@nums)))

(def sum-123 (make-sum '(1 2 3)))
(sum-123)  ;; → 6
```

## Data Structures

```cantrip
;; Strings
"hello world"

;; Symbols
'my-symbol

;; Lists (cons cells)
'(1 2 3)
(cons 0 '(1 2 3))  ;; → (0 1 2 3)

;; Vectors (arrays)
[1 2 3]
(vector 1 2 3)
(nth [10 20 30] 1)  ;; → 20
```

## Testing

Tests are written in Cantrip using `assert`:

```cantrip
;; Test passes if no trap occurs
(assert (= (+ 1 2) 3))

;; Test fails with trap
(assert (= (+ 1 2) 4))  ;; TRAP!

;; Comprehensive test
(defn test-continuations []
  (let [p (prompt)
        result (handler p
                 (+ 1 (raise p 10))
                 (fn [k v] (+ (resume k v) (resume k (+ v 1)))))]
    (assert (= result 23))))  ;; (1+10) + (1+11) = 23
```

## Bootstrap Process

Cantrip is a pure WASM project—no Rust, JavaScript, or other languages. The bootstrap uses hand-written WAT (WASM text format):

### Stage 0: Seed Compiler (WAT)

```bash
# Build Stage 0 from hand-written WAT
cd src/bootstrap
wat2wasm main.wat -o bootstrap.wasm
```

Stage 0 is intentionally minimal:
- Bump allocator for memory (starts at 0x2000)
- Input buffer: 0x0000-0x0FFF (4KB)
- Output buffer: 0x1000-0x1FFF (4KB)
- Cons cells, symbols in linear memory heap
- Basic S-expression reader (parens, symbols, numbers, strings)
- i32-only WAT code generator (human-readable output)

**Features supported in Stage 0**:
- `defn` - function definitions
- `deftype` - struct type definitions
- `let` - local bindings
- `if` - conditionals
- `+`, `-`, `*`, `/` - i32 arithmetic
- `<`, `>`, `<=`, `>=`, `=` - i32 comparisons

### Stage 1: Minimal Cantrip Compiler

```bash
# Stage 0 compiles Stage 1 (written in minimal Cantrip)
wasmtime stage0.wasm -- src/stage1/*.cant > stage1.wasm
```

Stage 1 adds:
- Full parser with all syntax
- Multiple numeric types (i32, i64, f32, f64)
- wasmgc integration
- Closures

### Stage 2: Self-Hosted

```bash
# Stage 1 compiles full Cantrip compiler
wasmtime stage1.wasm -- src/**/*.cant > cantrip.wasm

# Self-hosting: Cantrip compiles itself
wasmtime cantrip.wasm -- src/**/*.cant > cantrip2.wasm

# Verify: cantrip.wasm and cantrip2.wasm should be identical
diff cantrip.wasm cantrip2.wasm
```

## Running Tests

Tests are written in Cantrip and pass if they don't trap:

```bash
# Run all tests
for test in tests/**/*.cant; do
  wasmtime cantrip.wasm -- "$test" && echo "PASS: $test" || echo "FAIL: $test"
done
```

## Next Steps

1. **Read the WAT bootstrap**: Start with `bootstrap/stage0/reader.wat` to understand the foundation
2. **Run tests**: Tests are `.cant` files that pass if they don't trap
3. **Explore examples**: See `examples/` for more patterns
4. **Read the spec**: Full details in `specs/001-static-types-continuations/spec.md`

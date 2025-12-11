# Implementation Plan: Static Type System and Continuation Mechanism

**Branch**: `001-static-types-continuations` | **Date**: 2025-12-11 | **Spec**: [spec.md](./spec.md)
**Input**: Feature specification from `/specs/001-static-types-continuations/spec.md`

## Summary

Implement the Cantrip programming language: a statically-typed, s-expression-based language targeting WASM via wasmgc. The implementation follows a two-phase bootstrap strategy: (1) hand-written WAT bootstrap compiler with minimal feature set, (2) self-hosted Cantrip compiler. Core features include static typing with local inference, delimited multishot continuations via raise/handlers, and runtime code generation. All code compiles to human-readable WAT output.

## Technical Context

**Language/Version**: WAT (WASM text format) for bootstrap; Cantrip for self-hosted compiler
**Primary Dependencies**: wasmgc (WASM garbage collection proposal), wat2wasm (external assembler)
**Storage**: N/A (in-memory, WASM linear memory + GC heap)
**Testing**: Cantrip-native assertions via `(assert condition)` with WASM trap on failure
**Target Platform**: Any WASM runtime with wasmgc support (e.g., V8, SpiderMonkey, wasmtime with GC)
**Project Type**: Single project (compiler + runtime)
**Performance Goals**: Runtime code generation <100ms for simple expressions (SC-004)
**Constraints**: All heap allocation via wasmgc; bootstrap uses linear memory for string I/O
**Scale/Scope**: Bootstrap compiler is minimal (~1000-2000 lines WAT); self-hosted compiler expands feature set

## Constitution Check

*GATE: Must pass before Phase 0 research. Re-check after Phase 1 design.*

| Principle | Status | Evidence |
|-----------|--------|----------|
| I. Substrate-First Design | ✅ PASS | All features designed for language implementers (dynamic typing via `any`, continuations for control flow) |
| II. Minimal Core, Maximum Capability | ✅ PASS | Core limited to: continuations, closures, wasmgc, runtime codegen. Bootstrap intentionally minimal. |
| III. WASM Compatibility First | ✅ PASS | Outputs valid WAT; wasmgc is the only non-baseline extension (documented and required). |
| IV. Explicit Over Implicit | ✅ PASS | Types explicit at boundaries; raise/handler points syntactically visible; no hidden allocations. |
| V. Correctness Before Performance | ✅ PASS | Bootstrap prioritizes self-hosting capability over optimization; tests required per TS-*. |

**Runtime & Memory Constraints:**
- ✅ All heap allocation via wasmgc (FR-015)
- ✅ Multishot continuations supported (FR-008)
- ⚠️ Continuation serialization: DEFERRED (not in bootstrap scope, spec allows implementation-defined strategy)
- ✅ Runtime code validation (FR-013)
- ✅ Errors via WASM trap (FR-010, FR-039)

**Gate Result**: PASS - No violations requiring justification.

### Post-Phase 1 Re-evaluation

After completing design artifacts (data-model.md, contracts/, quickstart.md):

| Principle | Status | Evidence Post-Design |
|-----------|--------|----------------------|
| I. Substrate-First | ✅ PASS | wasmgc struct hierarchy designed for language implementers; `$value` root enables polymorphism |
| II. Minimal Core | ✅ PASS | Bootstrap limited to 6 forms (defn, deftype, let, if, ops); features deferred per BS-004 |
| III. WASM Compatibility | ✅ PASS | WAT output format; all struct types use standard wasmgc syntax |
| IV. Explicit Over Implicit | ✅ PASS | CPS frames explicitly captured; type annotations required at boundaries |
| V. Correctness Before Performance | ✅ PASS | Copy-on-invoke chosen over copy-on-capture for correctness; i31 optimization documented |

**Runtime & Memory Constraints Post-Design**:
- ✅ Memory Model: wasmgc structs defined in data-model.md; Stage 0 uses linear memory (documented exception)
- ⚠️ Continuation Serialization: DEFERRED to post-bootstrap (documented in research.md)
- ✅ Code Generation: FR-013 requires same type checking for runtime-generated code
- ✅ Error Handling: WASM trap on unhandled raise (FR-010) and unbox mismatch (FR-039)

**Outstanding Deferred Items**:
1. Continuation serialization (not required for initial implementation)
2. Optimization passes (after correctness verified)

**Final Gate Result**: PASS - Design compliant with constitution. Deferred items documented.

## Project Structure

### Documentation (this feature)

```text
specs/001-static-types-continuations/
├── plan.md              # This file
├── research.md          # Phase 0 output
├── data-model.md        # Phase 1 output
├── quickstart.md        # Phase 1 output
├── contracts/           # Phase 1 output
│   └── compiler-api.md  # Compiler function signatures
└── tasks.md             # Phase 2 output (/speckit.tasks command)
```

### Source Code (repository root)

```text
src/
├── bootstrap/           # Hand-written WAT bootstrap compiler
│   ├── lexer.wat        # Tokenizer for s-expressions
│   ├── parser.wat       # S-expr parser producing IR
│   ├── types.wat        # Type system and wasmgc struct definitions
│   ├── codegen.wat      # WAT code generation
│   └── main.wat         # Entry point, linear memory I/O
├── compiler/            # Self-hosted Cantrip compiler (written in Cantrip)
│   ├── lexer.cantrip
│   ├── parser.cantrip
│   ├── types.cantrip
│   ├── codegen.cantrip
│   └── main.cantrip
└── runtime/             # Runtime support (continuations, boxing)
    ├── continuations.wat  # Handler stack, raise/resume mechanics
    └── any.wat            # Boxing/unboxing for `any` type

tests/
├── bootstrap/           # Tests runnable with bootstrap compiler
│   ├── primitives.cantrip
│   ├── types.cantrip
│   └── functions.cantrip
├── self-hosted/         # Tests requiring full compiler
│   ├── continuations.cantrip
│   ├── any-type.cantrip
│   └── codegen.cantrip
└── harness/             # Test runner (Node.js or other WASM host)
    └── run-tests.js
```

**Structure Decision**: Single project with bootstrap/self-hosted separation. Bootstrap in `src/bootstrap/` (WAT), self-hosted in `src/compiler/` (Cantrip). Runtime primitives in `src/runtime/` (WAT). Tests split by compiler capability required.

## Complexity Tracking

No constitution violations requiring justification. Bootstrap strategy explicitly minimizes complexity per BS-004.

## Implementation Phases

### Phase 0: Research (NEEDS CLARIFICATION items)

No NEEDS CLARIFICATION items remain after `/speckit.clarify`. Research focuses on:

1. **wasmgc struct layout patterns** for cons cells, symbols, closures
2. **Continuation capture strategies** within WASM constraints
3. **WAT code generation patterns** for s-expr to stack-based conversion

### Phase 1: Design & Contracts

Artifacts to generate:
- `data-model.md`: Core type definitions (IR nodes, runtime types)
- `contracts/compiler-api.md`: Exported functions from bootstrap and self-hosted compilers
- `quickstart.md`: Getting started guide for running the bootstrap compiler

### Phase 2: Task Generation

Handled by `/speckit.tasks` command after Phase 1 completion.

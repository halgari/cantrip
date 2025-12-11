# Tasks: Static Type System and Continuation Mechanism

**Input**: Design documents from `/specs/001-static-types-continuations/`
**Prerequisites**: plan.md, spec.md, research.md, data-model.md, contracts/compiler-api.md

**Tests**: Per TS-001, tests are written in Cantrip itself using `(assert condition)`. Tests are included where they demonstrate language capabilities.

**Organization**: Tasks follow the bootstrap strategy:
- Phase 1-2: Setup and foundational infrastructure
- Phase 3: User Story 1 (Static Types) via Bootstrap Compiler
- Phase 4: User Story 2 (Dynamic Typing/`any`)
- Phase 5: User Story 3 (Continuations)
- Phase 6: User Story 4 (Runtime Code Generation)
- Phase 7: Self-Hosting Milestone
- Phase 8: Polish

## Format: `[ID] [P?] [Story] Description`

- **[P]**: Can run in parallel (different files, no dependencies)
- **[Story]**: Which user story this task belongs to (US1, US2, US3, US4)
- Include exact file paths in descriptions

---

## Phase 1: Setup (Project Infrastructure)

**Purpose**: Create project structure and build tooling

- [ ] T001 Create project directory structure per plan.md: `src/bootstrap/`, `src/compiler/`, `src/runtime/`, `tests/`
- [ ] T002 [P] Create build script for bootstrap compiler in `scripts/build-bootstrap.sh` (runs wat2wasm on src/bootstrap/*.wat)
- [ ] T003 [P] Create test harness in `tests/harness/run-tests.js` (Node.js host for WASM execution)
- [ ] T004 [P] Add .gitignore for generated .wasm files
- [ ] T005 Document build requirements (wat2wasm, Node.js with wasmgc) in README.md

---

## Phase 2: Foundational (Bootstrap Core Infrastructure)

**Purpose**: Core WAT infrastructure that ALL user stories depend on

**⚠️ CRITICAL**: Bootstrap compiler must be complete before any Cantrip code can be compiled

### Memory and Allocation

- [ ] T006 Implement linear memory layout (input: 0x0000-0x0FFF, output: 0x1000-0x1FFF, heap: 0x2000+) in `src/bootstrap/memory.wat`
- [ ] T007 Implement bump allocator `$alloc` function in `src/bootstrap/memory.wat`
- [ ] T008 Implement string read/write utilities (read_byte, write_byte, write_string) in `src/bootstrap/memory.wat`

### Lexer

- [ ] T009 Define token types (LPAREN, RPAREN, LBRACKET, RBRACKET, SYMBOL, NUMBER, STRING) in `src/bootstrap/lexer.wat`
- [ ] T010 Implement `$skip_whitespace` and `$skip_comment` in `src/bootstrap/lexer.wat`
- [ ] T011 Implement `$peek` and `$advance` for character stream in `src/bootstrap/lexer.wat`
- [ ] T012 Implement `$read_symbol` (alphanumeric + punctuation) in `src/bootstrap/lexer.wat`
- [ ] T013 Implement `$read_number` (i32 integer literals) in `src/bootstrap/lexer.wat`
- [ ] T014 Implement `$read_string` (double-quoted, basic escapes) in `src/bootstrap/lexer.wat`
- [ ] T015 Implement main `$next_token` dispatcher in `src/bootstrap/lexer.wat`

### Parser (S-expression Reader)

- [ ] T016 Define AST node types (CONS, SYMBOL, NUMBER, STRING, VECTOR, NIL) in `src/bootstrap/parser.wat`
- [ ] T017 Implement `$alloc_cons`, `$alloc_symbol`, `$alloc_number`, `$alloc_string` in `src/bootstrap/parser.wat`
- [ ] T018 Implement `$read_list` (recursive, handles `)` terminator) in `src/bootstrap/parser.wat`
- [ ] T019 Implement `$read_vector` (handles `]` terminator) in `src/bootstrap/parser.wat`
- [ ] T020 Implement main `$read` dispatcher in `src/bootstrap/parser.wat`
- [ ] T021 Implement `$read_all` to parse multiple top-level forms in `src/bootstrap/parser.wat`

### Symbol Table

- [ ] T022 Implement symbol interning table (hash map: string → symbol ID) in `src/bootstrap/symbols.wat`
- [ ] T023 Implement `$intern_symbol` function in `src/bootstrap/symbols.wat`
- [ ] T024 Pre-intern keywords: `defn`, `deftype`, `let`, `if`, `+`, `-`, `*`, `/`, `<`, `>`, `<=`, `>=`, `=` in `src/bootstrap/symbols.wat`

**Checkpoint**: Parser can read `(defn add [x i32] (+ x 1))` into AST

---

## Phase 3: User Story 1 - Compile Statically Typed Code (Priority: P1) 🎯 MVP

**Goal**: Bootstrap compiler can compile simple statically-typed functions to WAT

**Independent Test**: Compile `(defn add [x i32, y i32] (+ x y))`, assemble with wat2wasm, execute and verify result

### Type System (Bootstrap)

- [ ] T025 [US1] Define type representation in linear memory (kind, name, fields) in `src/bootstrap/types.wat`
- [ ] T026 [US1] Implement primitive type constants (TYPE_I32, TYPE_I64, TYPE_F32, TYPE_F64) in `src/bootstrap/types.wat`
- [ ] T027 [US1] Implement `$parse_type_annotation` to extract type from `[param type]` syntax in `src/bootstrap/types.wat`
- [ ] T028 [US1] Implement type environment (scope stack with variable→type bindings) in `src/bootstrap/types.wat`
- [ ] T029 [US1] Implement `$lookup_type` to resolve variable types from environment in `src/bootstrap/types.wat`
- [ ] T030 [US1] Implement `$check_type_match` for type comparison in `src/bootstrap/types.wat`

### Code Generator (Bootstrap)

- [ ] T031 [US1] Implement WAT output buffer management (write_wat, emit_indent) in `src/bootstrap/codegen.wat`
- [ ] T032 [US1] Implement `$emit_module_header` in `src/bootstrap/codegen.wat`
- [ ] T033 [US1] Implement `$emit_func_signature` for function type declarations in `src/bootstrap/codegen.wat`
- [ ] T034 [US1] Implement `$emit_literal` for i32 constants in `src/bootstrap/codegen.wat`
- [ ] T035 [US1] Implement `$emit_local_get` and `$emit_local_set` in `src/bootstrap/codegen.wat`
- [ ] T036 [US1] Implement `$emit_binop` for arithmetic (+, -, *, /) mapping to i32.add etc. in `src/bootstrap/codegen.wat`
- [ ] T037 [US1] Implement `$emit_comparison` for <, >, <=, >=, = in `src/bootstrap/codegen.wat`
- [ ] T038 [US1] Implement `$emit_if` for conditional expressions in `src/bootstrap/codegen.wat`
- [ ] T039 [US1] Implement `$emit_let` for local variable bindings in `src/bootstrap/codegen.wat`
- [ ] T040 [US1] Implement `$emit_call` for function calls in `src/bootstrap/codegen.wat`
- [ ] T041 [US1] Implement `$emit_defn` to compile function definitions in `src/bootstrap/codegen.wat`
- [ ] T042 [US1] Implement `$emit_module_footer` and exports in `src/bootstrap/codegen.wat`

### Compiler Entry Point

- [ ] T043 [US1] Implement main `$compile` function (read→parse→typecheck→emit) in `src/bootstrap/main.wat`
- [ ] T044 [US1] Implement error reporting with line/column in `src/bootstrap/main.wat`
- [ ] T045 [US1] Export `compile` and `get_error` functions in `src/bootstrap/main.wat`

### Tests for User Story 1

- [ ] T046 [P] [US1] Create test: compile `(defn id [x i32] x)` in `tests/bootstrap/identity.cantrip`
- [ ] T047 [P] [US1] Create test: compile `(defn add [x i32, y i32] (+ x y))` in `tests/bootstrap/arithmetic.cantrip`
- [ ] T048 [P] [US1] Create test: compile `(defn max [a i32, b i32] (if (> a b) a b))` in `tests/bootstrap/conditional.cantrip`
- [ ] T049 [P] [US1] Create test: compile `(let [x 5, y 10] (+ x y))` in `tests/bootstrap/let-binding.cantrip`
- [ ] T050 [US1] Create test runner for bootstrap tests in `tests/harness/run-bootstrap-tests.js`

**Checkpoint**: Bootstrap compiler produces valid WAT for simple functions; wat2wasm succeeds; tests pass

---

## Phase 4: User Story 2 - Dynamic Typing with `any` (Priority: P2)

**Goal**: Self-hosted compiler supports `any` type with box/unbox/type-of

**Independent Test**: Box an i32, check type-of, unbox successfully; verify unbox with wrong type traps

**Dependencies**: Requires Stage 1 compiler (written in Cantrip, compiled by bootstrap)

### wasmgc Type Definitions

- [ ] T051 [US2] Define `$value` root struct type in `src/runtime/types.wat`
- [ ] T052 [P] [US2] Define `$boxed-i32`, `$boxed-i64`, `$boxed-f32`, `$boxed-f64` struct types in `src/runtime/types.wat`
- [ ] T053 [P] [US2] Define `$string`, `$symbol`, `$cons`, `$vector` struct types in `src/runtime/types.wat`

### Boxing Runtime

- [ ] T054 [US2] Implement `$box_i32`, `$box_i64`, `$box_f32`, `$box_f64` functions in `src/runtime/any.wat`
- [ ] T055 [US2] Implement `$unbox_i32`, `$unbox_i64`, etc. with type check and trap in `src/runtime/any.wat`
- [ ] T056 [US2] Implement `$type_of` using ref.test to return type tag in `src/runtime/any.wat`

### Self-Hosted Compiler: any Support

- [ ] T057 [US2] Add `any` type to type system in `src/compiler/types.cantrip`
- [ ] T058 [US2] Implement `box` special form compilation in `src/compiler/codegen.cantrip`
- [ ] T059 [US2] Implement `unbox` special form compilation in `src/compiler/codegen.cantrip`
- [ ] T060 [US2] Implement `type-of` function compilation in `src/compiler/codegen.cantrip`

### Tests for User Story 2

- [ ] T061 [P] [US2] Create test: `(assert (= (type-of (box 42)) TYPE_I32))` in `tests/self-hosted/any-type.cantrip`
- [ ] T062 [P] [US2] Create test: `(assert (= (unbox i32 (box 42)) 42))` in `tests/self-hosted/any-type.cantrip`
- [ ] T063 [US2] Create test: verify unbox with wrong type traps in `tests/self-hosted/any-trap.cantrip`

**Checkpoint**: `any` type works; dynamic language patterns enabled

---

## Phase 5: User Story 3 - Delimited Continuations (Priority: P3)

**Goal**: Self-hosted compiler supports handler/raise/resume for multishot continuations

**Independent Test**: Establish handler, raise to it, resume continuation twice with different values

**Dependencies**: Requires `any` type for handler values

### Continuation Runtime

- [ ] T064 [US3] Define `$handler`, `$frame`, `$continuation` struct types in `src/runtime/continuations.wat`
- [ ] T065 [US3] Implement handler stack (global linked list) in `src/runtime/continuations.wat`
- [ ] T066 [US3] Implement `$push_handler` and `$pop_handler` in `src/runtime/continuations.wat`
- [ ] T067 [US3] Implement `$find_handler` (walk stack matching prompt via ref.eq) in `src/runtime/continuations.wat`
- [ ] T068 [US3] Implement `$capture_continuation` (save frame chain) in `src/runtime/continuations.wat`
- [ ] T069 [US3] Implement `$clone_frames` for multishot support in `src/runtime/continuations.wat`
- [ ] T070 [US3] Implement `$resume_continuation` in `src/runtime/continuations.wat`

### Self-Hosted Compiler: Continuation Support

- [ ] T071 [US3] Implement `prompt` special form (creates unique prompt value) in `src/compiler/codegen.cantrip`
- [ ] T072 [US3] Implement `handler` special form compilation in `src/compiler/codegen.cantrip`
- [ ] T073 [US3] Implement `raise` special form compilation in `src/compiler/codegen.cantrip`
- [ ] T074 [US3] Implement `resume` function compilation in `src/compiler/codegen.cantrip`
- [ ] T075 [US3] Implement `rethrow` function compilation in `src/compiler/codegen.cantrip`
- [ ] T076 [US3] Implement wildcard handler matching in `src/compiler/codegen.cantrip`

### Tests for User Story 3

- [ ] T077 [P] [US3] Create test: simple handler/raise in `tests/self-hosted/continuations.cantrip`
- [ ] T078 [P] [US3] Create test: nested handlers in `tests/self-hosted/nested-handlers.cantrip`
- [ ] T079 [P] [US3] Create test: multishot resume in `tests/self-hosted/multishot.cantrip`
- [ ] T080 [US3] Create test: exception pattern (try/catch via handlers) in `tests/self-hosted/exceptions.cantrip`

**Checkpoint**: Continuations work; exception/generator patterns implementable

---

## Phase 6: User Story 4 - Runtime Code Generation (Priority: P4)

**Goal**: Self-hosted compiler supports `parse` and `compile` for runtime code generation

**Independent Test**: Parse `"(+ 1 2)"`, compile result, execute and verify returns 3

**Dependencies**: Requires all type system features

### Parser in Cantrip

- [ ] T081 [US4] Implement lexer in Cantrip in `src/compiler/lexer.cantrip`
- [ ] T082 [US4] Implement parser producing cons/symbol/vector AST in `src/compiler/parser.cantrip`
- [ ] T083 [US4] Implement `parse` function (string → AST) in `src/compiler/parser.cantrip`
- [ ] T084 [US4] Implement parse error with line/column in `src/compiler/parser.cantrip`

### Runtime Compiler

- [ ] T085 [US4] Implement `compile` function (AST → closure) in `src/compiler/codegen.cantrip`
- [ ] T086 [US4] Implement quasiquote/unquote/splice in `src/compiler/parser.cantrip`
- [ ] T087 [US4] Verify runtime-compiled code undergoes same type checking in `src/compiler/types.cantrip`

### Tests for User Story 4

- [ ] T088 [P] [US4] Create test: `(assert (= ((compile '(fn [] 42))) 42))` in `tests/self-hosted/codegen.cantrip`
- [ ] T089 [P] [US4] Create test: parse + compile + execute in `tests/self-hosted/parse-compile.cantrip`
- [ ] T090 [US4] Create test: quasiquote template generation in `tests/self-hosted/quasiquote.cantrip`

**Checkpoint**: Homoiconic metaprogramming works; REPL possible

---

## Phase 7: Self-Hosting Milestone 🎯

**Goal**: Cantrip compiler can compile itself

- [ ] T091 Write Stage 1 compiler in Cantrip: `src/compiler/main.cantrip` (entry point)
- [ ] T092 Compile Stage 1 with bootstrap: `bootstrap.wasm src/compiler/*.cantrip > stage1.wat`
- [ ] T093 Assemble Stage 1: `wat2wasm stage1.wat -o stage1.wasm`
- [ ] T094 Compile Stage 2 with Stage 1: `stage1.wasm src/compiler/*.cantrip > stage2.wat`
- [ ] T095 Verify Stage 2 output matches Stage 1 (self-hosting achieved)
- [ ] T096 Create self-hosting verification script in `scripts/verify-self-host.sh`

**Checkpoint**: Self-hosting achieved; bootstrap no longer required

---

## Phase 8: Polish & Cross-Cutting Concerns

**Purpose**: Documentation, validation, optimization

- [ ] T097 [P] Update quickstart.md with actual working examples
- [ ] T098 [P] Add comprehensive error messages to bootstrap compiler
- [ ] T099 [P] Add comprehensive error messages to self-hosted compiler
- [ ] T100 Run all success criteria validations (SC-001 through SC-007)
- [ ] T101 Performance test: runtime codegen <100ms (SC-004)
- [ ] T102 Stress test: multishot continuation 1000 invocations (SC-005)
- [ ] T103 [P] Document WAT output format conventions
- [ ] T104 Final code cleanup and comment documentation

---

## Dependencies & Execution Order

### Phase Dependencies

```
Phase 1 (Setup)
    ↓
Phase 2 (Foundational - Bootstrap Infrastructure)
    ↓
Phase 3 (US1 - Static Types) ← MVP CHECKPOINT
    ↓
Phase 4 (US2 - any Type)
    ↓
Phase 5 (US3 - Continuations)
    ↓
Phase 6 (US4 - Runtime Codegen)
    ↓
Phase 7 (Self-Hosting)
    ↓
Phase 8 (Polish)
```

### User Story Dependencies

- **US1 (Static Types)**: Foundational - enables all other stories
- **US2 (any Type)**: Requires US1 (static type system must work first)
- **US3 (Continuations)**: Requires US2 (handlers use `any` for values)
- **US4 (Runtime Codegen)**: Requires US1-US3 (full type system needed)

### Within Each Phase

- Memory/infrastructure before parsing
- Lexer before parser
- Parser before type system
- Type system before code generation
- Code generation before integration

### Parallel Opportunities

**Phase 2 (after T008)**:
```bash
# Lexer tasks in parallel:
T009, T010, T011, T012, T013, T014 → then T015
```

**Phase 3 (after T030)**:
```bash
# Code generator tasks in parallel:
T031, T032, T033, T034, T035, T036, T037 → then T038-T042
```

**Phase 4-6**:
```bash
# wasmgc type definitions in parallel:
T051, T052, T053

# Tests within each story in parallel:
T046, T047, T048, T049
T061, T062
T077, T078, T079
```

---

## Parallel Example: Bootstrap Lexer

```bash
# After memory utilities (T006-T008) complete, launch lexer tasks:
Task: "Define token types in src/bootstrap/lexer.wat"           # T009
Task: "Implement skip_whitespace in src/bootstrap/lexer.wat"    # T010
Task: "Implement peek/advance in src/bootstrap/lexer.wat"       # T011
Task: "Implement read_symbol in src/bootstrap/lexer.wat"        # T012
Task: "Implement read_number in src/bootstrap/lexer.wat"        # T013
Task: "Implement read_string in src/bootstrap/lexer.wat"        # T014

# Then combine in dispatcher:
Task: "Implement next_token dispatcher in src/bootstrap/lexer.wat"  # T015
```

---

## Implementation Strategy

### MVP First (User Story 1 Only)

1. Complete Phase 1: Setup
2. Complete Phase 2: Foundational (bootstrap infrastructure)
3. Complete Phase 3: User Story 1 (static types)
4. **STOP and VALIDATE**: Bootstrap compiles simple functions to valid WAT
5. This proves the core compiler pipeline works

### Incremental Delivery

1. Setup + Foundational → Bootstrap infrastructure ready
2. Add US1 (Static Types) → **MVP: compile simple functions**
3. Add US2 (any Type) → Dynamic language support enabled
4. Add US3 (Continuations) → Advanced control flow enabled
5. Add US4 (Runtime Codegen) → Full metaprogramming enabled
6. Self-Hosting → Bootstrap becomes historical artifact

### Bootstrap-First Strategy

The bootstrap compiler (hand-written WAT) must be complete before ANY Cantrip code runs:

```
Bootstrap (WAT)           Self-Hosted (Cantrip)
==============           ===================
Phase 1-3: T001-T050     Phase 4-6: T051-T090

Bootstrap compiles Cantrip → Self-hosted compiler
                           ↓
                    Self-hosting achieved (Phase 7)
```

---

## Notes

- All WAT files go in `src/bootstrap/` (hand-written)
- All Cantrip files go in `src/compiler/` (compiled by bootstrap)
- Runtime WAT in `src/runtime/` (shared by both compilers)
- Tests in `tests/bootstrap/` run with bootstrap compiler
- Tests in `tests/self-hosted/` require Stage 1+ compiler
- Per TS-001: Tests use `(assert condition)`, pass if no trap
- Per BS-004: Continuations deferred to self-hosted compiler

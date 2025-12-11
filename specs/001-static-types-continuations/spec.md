# Feature Specification: Static Type System and Continuation Mechanism

**Feature Branch**: `001-static-types-continuations`
**Created**: 2025-12-10
**Status**: Draft
**Input**: User description: "although this is a lisp, the types of all variables are static (in a wasm sense) when compiled. Users implementing a dynamic language on cantrip must wrap all values. Continuations work via providing a value that sits on the stack, a `raise` call is provided a variable instance, the system finds the first handler with a matching instance, and then creates a continuation for that handler. Cantrip, it's parser, and basic instructions are all implemented in WASM"

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Compile Statically Typed Code (Priority: P1)

As a language implementer, I want to compile Cantrip code where all variables have static types known at compile time, so that the resulting WASM module is type-safe and can interoperate with other WASM modules.

**Why this priority**: Static typing is the foundation of all Cantrip code. Without compile-time type resolution, no other features can function correctly. This enables the core value proposition of being a WASM substrate.

**Independent Test**: Can be fully tested by compiling simple expressions with explicit types and verifying the output WASM validates correctly.

**Acceptance Scenarios**:

1. **Given** a Cantrip expression with typed variables, **When** compiled, **Then** the resulting WASM module passes validation and all variable types match their WASM equivalents.
2. **Given** a Cantrip expression with mismatched types, **When** compiled, **Then** the compiler rejects the code with a clear type error message.
3. **Given** a closure that captures typed variables, **When** compiled, **Then** the closure's captured environment preserves the static types of all captured variables.

---

### User Story 2 - Implement Dynamic Language Value Wrapping (Priority: P2)

As a dynamic language implementer building on Cantrip, I want to wrap values in a uniform container type, so that I can implement runtime type dispatch and dynamic typing semantics on top of Cantrip's static type system.

**Why this priority**: This is the primary use case for language implementers. It enables Cantrip to serve as a substrate for languages like Scheme, Python, or JavaScript runtimes. Depends on the static type system being functional first.

**Independent Test**: Can be fully tested by defining a wrapper type, wrapping values of different underlying types, and dispatching based on runtime type tags.

**Acceptance Scenarios**:

1. **Given** a wrapper type definition, **When** values of different static types are wrapped, **Then** each wrapped value retains its payload and can be unwrapped to the correct type.
2. **Given** wrapped values, **When** runtime type inspection is performed, **Then** the wrapper correctly identifies the underlying type.
3. **Given** a wrapped value, **When** unwrapped with the wrong expected type, **Then** the operation fails predictably (per the language implementer's design).

---

### User Story 3 - Use Delimited Continuations with Raise and Handlers (Priority: P3)

As a language implementer, I want to use delimited continuations via `raise` and handlers, so that I can implement advanced control flow features like exceptions, generators, coroutines, or algebraic effects in my target language.

**Why this priority**: Continuations are the advanced control flow primitive that differentiates Cantrip. Requires static types and potentially value wrapping to be useful in practice.

**Independent Test**: Can be fully tested by establishing a handler, raising to it, capturing the continuation, and resuming it with different values.

**Acceptance Scenarios**:

1. **Given** a handler established with a specific prompt variable, **When** `raise` is called with that variable, **Then** control transfers to the handler with a captured continuation.
2. **Given** a captured continuation, **When** invoked with a value, **Then** execution resumes at the raise point with that value.
3. **Given** multiple nested handlers, **When** `raise` is called, **Then** the innermost handler matching the prompt variable is selected.
4. **Given** a captured continuation (multishot), **When** invoked multiple times with different values, **Then** each invocation correctly resumes independent execution.

---

### User Story 4 - Parse and Execute Cantrip Code (Priority: P4)

As a Cantrip user, I want to parse Cantrip source code and compile it to executable WASM at runtime, so that I can build REPLs, scripting engines, or self-modifying programs.

**Why this priority**: Runtime code generation is a differentiating feature but depends on all other systems being functional. Enables the "Lisp in WASM" experience.

**Independent Test**: Can be fully tested by parsing a string containing Cantrip code, compiling it, and executing the resulting function.

**Acceptance Scenarios**:

1. **Given** valid Cantrip source code as a string, **When** parsed, **Then** an internal representation suitable for compilation is produced.
2. **Given** a parsed Cantrip form, **When** compiled at runtime, **Then** a callable WASM function is produced.
3. **Given** invalid Cantrip source code, **When** parsed, **Then** a descriptive parse error is produced.

---

### Edge Cases

- When `raise` is called with no matching handler: WASM trap terminates execution (use wildcard handler to catch all)
- All continuations are multishot and remain valid indefinitely; no single-shot restriction exists
- How does garbage collection interact with captured continuations? (Continuations must be GC-managed)
- What happens when runtime-generated code has type errors? (Compile-time errors at runtime compilation)
- Recursive types use self-reference by name within `deftype`: e.g., `(deftype Cons [head Value, tail (ref Cons)])`
- When a handler rethrows and no subsequent handler matches: WASM trap terminates execution

## Clarifications

### Session 2025-12-10

- Q: What syntax style should Cantrip use? → A: WASM text format base with Clojure-style `[]` and `()` for clarity, no `$` prefix on identifiers
- Q: What types are supported? → A: All standard WASM types plus wasmgc structs and refs (user-definable)
- Q: How should type annotations be handled? → A: Local inference within functions, explicit at boundaries; operators (+, -, etc.) are polymorphic on their types
- Q: What happens when raise has no matching handler? → A: WASM trap (unrecoverable); handlers can use wildcard filter to catch all raises; rethrow allows handler to decline and re-raise
- Q: What is the semantic distinction between `[]` and `()`? → A: `()` for function calls and special forms, `[]` for parameter lists and bindings (Clojure style)
- Q: Is the language homoiconic? → A: Yes, code can be represented as data structures; `compile` accepts quoted forms directly without string parsing
- Q: What metaprogramming support? → A: Quasiquote/unquote/splice syntax like Clojure: `` `(+ ~x ~@b) ``
- Q: What additional data types beyond WASM primitives? → A: Strings, symbols, lists (cons cells), and arrays (vector literal form)
- Q: What literal syntax for data types? → A: Clojure-style: `"string"` for strings, `'symbol` for symbols, `'(1 2 3)` for lists, `[1 2 3]` for vectors
- Q: Continuation capture strategy? → A: Implementation-defined; language semantics don't prescribe copy-on-capture vs copy-on-invoke
- Q: Single-shot continuation behavior? → A: No single-shot mode; all continuations are multishot by default and remain valid indefinitely
- Q: What does `compile` return? → A: A reference to a closure object containing the funcref and all closed-over values, directly callable
- Q: Recursive type definition syntax? → A: Self-reference by name; type name is available within its own definition, e.g., `(deftype Cons [head Value, tail (ref Cons)])`

### Session 2025-12-11

- Q: How does dynamic typing work in Cantrip? → A: Built-in `any` type serves as a generic box; casting to/from `any` performs boxing/unboxing via dedicated functions
- Q: What is the minimum viable feature set for the bootstrap compiler? → A: Self-hosting minimum: defn, deftype, let, if, basic ops, s-expr parsing
- Q: How should Cantrip handle WASM's stack-based nature? → A: Fully abstract; compiler manages stack, users write pure expressions
- Q: What output format should the Cantrip compiler produce? → A: WAT (WASM text format) requiring external assembly
- Q: What data structure should represent parsed Cantrip code? → A: Cantrip's own data types (cons cells, symbols, vectors as wasmgc structs)
- Q: How should the bootstrap compiler handle string I/O? → A: Linear memory; read source from memory, write WAT to memory
- Q: What happens on unbox type mismatch? → A: WASM trap (unrecoverable termination)
- Q: Can code inspect boxed value types? → A: Yes, via `type-of` function returning a type tag/descriptor for comparison
- Q: How should tests be implemented? → A: Tests should be written in Cantrip itself where possible, kept concise to demonstrate the language's power
- Q: How do test assertions work? → A: `(assert condition)` traps on false; test passes if no trap occurs

## Requirements *(mandatory)*

### Functional Requirements

**Syntax & Compilation Model**

- **FR-042**: The compiler MUST fully abstract WASM's stack-based execution model; users write pure s-expressions without explicit stack manipulation.
- **FR-043**: The compiler MUST automatically manage push/pop sequences when emitting WAT from Cantrip expressions.
- **FR-044**: The compiler MUST output WAT (WASM text format); an external tool (e.g., `wat2wasm`) is required to assemble to binary.
- **FR-045**: The WAT output MUST be human-readable for debugging and inspection purposes.
- **FR-017**: The syntax MUST be based on WASM text format with Clojure-inspired modifications for readability.
- **FR-018**: Variable and function names MUST NOT require `$` prefix or other visual clutter.
- **FR-019**: The syntax MUST use `()` for function calls and special forms, and `[]` for parameter lists and bindings (Clojure conventions).
- **FR-020**: The parser MUST accept all standard WASM primitive types (i32, i64, f32, f64, v128, funcref, externref).
- **FR-021**: Users MUST be able to define wasmgc struct types in Cantrip code.
- **FR-022**: Users MUST be able to define and use wasmgc ref types in Cantrip code.
- **FR-028**: String literals MUST use double-quote syntax: `"string"`.
- **FR-029**: Symbol literals MUST use quote prefix: `'symbol`.
- **FR-030**: List literals MUST use quoted parentheses: `'(1 2 3)`.
- **FR-031**: Vector/array literals MUST use square brackets: `[1 2 3]`.
- **FR-034**: Recursive type definitions MUST allow self-reference by name within `deftype`, e.g., `(deftype Cons [head Value, tail (ref Cons)])`.

**Type System**

- **FR-001**: The compiler MUST resolve all variable types at compile time to WASM-compatible types.
- **FR-002**: The compiler MUST reject programs with type mismatches at compile time with clear error messages.
- **FR-003**: The type system MUST support defining custom compound types (structs/records) for value wrapping.
- **FR-004**: Closure environments MUST preserve the static types of all captured variables.
- **FR-023**: Function signatures and module boundaries MUST have explicit type annotations.
- **FR-024**: Types within function bodies MAY be inferred from context (local type inference).
- **FR-025**: Arithmetic and comparison operators (+, -, *, /, <, >, etc.) MUST be polymorphic across compatible numeric types.
- **FR-035**: The type system MUST provide a built-in `any` type that serves as a generic box for dynamic typing.
- **FR-036**: Boxing (casting a typed value to `any`) MUST be performed via a dedicated `box` function.
- **FR-037**: Unboxing (casting from `any` to a specific type) MUST be performed via a dedicated `unbox` function.
- **FR-038**: The `any` type MUST be able to hold values of any other Cantrip type.
- **FR-039**: Unboxing with an incorrect type expectation MUST trigger a WASM trap (unrecoverable termination).
- **FR-040**: A `type-of` function MUST be provided to inspect the runtime type of a boxed `any` value.
- **FR-041**: The `type-of` function MUST return a type tag/descriptor that can be compared to determine the boxed type before unboxing.

**Continuation Mechanism**

- **FR-005**: The system MUST support establishing handlers that are identified by a prompt variable instance.
- **FR-006**: The `raise` operation MUST search the stack for the first handler matching the provided prompt variable.
- **FR-007**: When a matching handler is found, a continuation MUST be created capturing the execution state up to that handler.
- **FR-008**: Continuations MUST support multishot semantics (can be invoked multiple times).
- **FR-009**: Invoking a continuation MUST resume execution at the raise point with the provided value.
- **FR-010**: When no matching handler exists for a `raise`, the system MUST trigger a WASM trap (unrecoverable termination).
- **FR-026**: Handlers MUST support a wildcard filter value that matches any raised prompt variable.
- **FR-027**: The system MUST provide a `rethrow` operation allowing a handler to decline handling and propagate the raise to the next matching handler.

**Runtime Code Generation**

- **FR-011**: The parser MUST be implemented in WASM and callable from Cantrip code.
- **FR-046**: The parser MUST produce Cantrip's own data types (cons cells, symbols, vectors) as the intermediate representation.
- **FR-047**: The IR MUST be implemented as wasmgc structs, enabling homoiconic code-as-data manipulation.
- **FR-012**: Parsed Cantrip forms MUST be compilable to WASM functions at runtime.
- **FR-032**: The `compile` function MUST return a closure object reference containing the funcref and all closed-over values.
- **FR-033**: Closure objects returned by `compile` MUST be directly callable without additional instantiation steps.
- **FR-013**: Runtime-generated code MUST undergo the same type checking as statically compiled code.
- **FR-014**: Parse errors MUST provide source location and descriptive error messages.

**Memory Management**

- **FR-015**: All heap-allocated values, including continuations, MUST be managed by wasmgc.
- **FR-016**: Captured continuations MUST remain valid as long as they are reachable.

### Key Entities

- **Type**: Represents a static type in the Cantrip type system. Includes primitive WASM types (i32, i64, f32, f64, ref types) and user-defined compound types.
- **Prompt Variable**: A runtime value used to identify and match handlers. Acts as the "tag" for continuation delimitation.
- **Handler**: A construct that establishes a continuation delimiter. Associated with a prompt variable and contains code to execute when raised to.
- **Continuation**: A captured execution state from a raise point to its matching handler. Supports invocation (possibly multiple times) to resume execution.
- **Wrapped Value / `any`**: The built-in `any` type serves as the universal box type. Dynamic language implementers use `box`/`unbox` functions to wrap and unwrap values with runtime type information.

### Assumptions

- WASM runtime supports wasmgc (garbage collection proposal)
- Stack inspection for handler matching is feasible within WASM constraints
- Multishot continuations can be implemented by copying/cloning the relevant stack segment (strategy is implementation-defined)
- The Cantrip parser produces an AST or similar intermediate representation

### Bootstrap Strategy

- **BS-001**: The bootstrap compiler MUST be hand-written in WAT (WASM text format).
- **BS-002**: The bootstrap compiler MUST implement the self-hosting minimum feature set: `defn`, `deftype`, `let`, `if`, basic arithmetic/comparison operators, and s-expr parsing.
- **BS-003**: The bootstrap compiler MUST be sufficient to compile the Cantrip compiler written in Cantrip itself.
- **BS-004**: Features beyond the bootstrap minimum (continuations, `raise`/handlers, `compile`, full `any` type support) MAY be deferred to the self-hosted compiler.
- **BS-005**: The bootstrap compiler is transitional; once self-hosting is achieved, it is no longer required for development.
- **BS-006**: The bootstrap compiler MUST use WASM linear memory for string I/O: source code read from memory, WAT output written to memory.
- **BS-007**: The host environment is responsible for loading source into linear memory and extracting WAT output from linear memory.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: All valid Cantrip programs compile without runtime type errors; 100% of type errors are caught at compile time.
- **SC-002**: Language implementers can define wrapper types and perform type dispatch within 10 lines of Cantrip code.
- **SC-003**: A simple exception-handling pattern (try/catch equivalent) using continuations can be implemented in under 20 lines of Cantrip code.
- **SC-004**: Runtime code generation (parse + compile + execute) completes for simple expressions within 100ms on standard hardware.
- **SC-005**: Multishot continuations can be invoked at least 1000 times without memory leaks or corruption.
- **SC-006**: Nested handler scenarios (3+ levels deep) resolve to the correct handler 100% of the time.
- **SC-007**: Parse errors include line and column information for 100% of syntax errors.

### Testing Strategy

- **TS-001**: Tests SHOULD be implemented in Cantrip itself wherever possible, demonstrating the language's capabilities.
- **TS-002**: Tests SHOULD be kept concise to showcase the expressive power of Cantrip.
- **TS-003**: Only bootstrap/infrastructure tests that cannot be written in Cantrip MAY use external test frameworks.
- **TS-004**: Test assertions MUST use `(assert condition)` which triggers a WASM trap on false.
- **TS-005**: A test MUST be considered passing if it completes without a trap.

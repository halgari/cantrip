<!--
  SYNC IMPACT REPORT
  ==================
  Version change: N/A (initial) → 1.0.0

  Modified principles: N/A (initial creation)

  Added sections:
  - Core Principles (5 principles defined)
  - Runtime & Memory Constraints
  - Development Workflow
  - Governance

  Removed sections: N/A (initial creation)

  Templates requiring updates:
  - .specify/templates/plan-template.md: ✅ No changes required (generic template)
  - .specify/templates/spec-template.md: ✅ No changes required (generic template)
  - .specify/templates/tasks-template.md: ✅ No changes required (generic template)
  - .specify/templates/commands/*.md: ✅ No command files present

  Follow-up TODOs: None
-->

# Cantrip Constitution

## Core Principles

### I. Substrate-First Design

All features MUST be designed with the primary goal of supporting other language runtimes
built on top of Cantrip. Design decisions prioritize extensibility and composability over
end-user ergonomics. Features that benefit only direct Cantrip users MUST be justified
against the substrate use case.

**Rationale**: Cantrip exists to enable language implementers, not primarily as an
end-user language. Every feature should answer: "How does this help someone build
a language runtime on WASM?"

### II. Minimal Core, Maximum Capability

The core language MUST remain small and targeted. New primitives are added only when they
cannot be expressed through existing mechanisms. The feature set is:
- Multishot multi-prompt delimited continuations (control flow substrate)
- Closures (function abstraction substrate)
- Garbage collection via wasmgc (memory management substrate)
- Runtime code generation and compilation (metaprogramming substrate)

Additional features MUST demonstrate they serve the substrate mission before inclusion.

**Rationale**: A minimal core reduces implementation complexity, improves portability,
and makes Cantrip easier to reason about for language implementers building on top of it.

### III. WASM Compatibility First

All language features MUST compile to valid WASM that runs on standard WASM runtimes.
Features that require non-standard WASM extensions MUST be clearly documented and
gated behind feature flags. The wasmgc garbage collector is the sole exception as it
is the chosen memory management strategy.

**Rationale**: Cantrip's value proposition depends on broad WASM runtime compatibility.
Non-portable features undermine the substrate mission.

### IV. Explicit Over Implicit

Runtime behavior MUST be predictable and explicit. Implicit conversions, hidden
allocations, and magic behavior are prohibited. Continuation capture and resumption
points MUST be syntactically visible. Memory allocation patterns MUST be
documentable and predictable.

**Rationale**: Language implementers building on Cantrip need to reason precisely
about runtime behavior to implement their own semantics correctly.

### V. Correctness Before Performance

Implementation correctness takes precedence over optimization. Performance
improvements MUST NOT alter observable semantics. Optimizations MUST be validated
against a comprehensive test suite covering continuation behavior, closure
semantics, and garbage collection interactions.

**Rationale**: Subtle bugs in a substrate language propagate to all languages built
on top of it. A correct but slower implementation is more valuable than a fast but
subtly broken one.

## Runtime & Memory Constraints

The following constraints apply to all Cantrip development:

- **Memory Model**: All heap allocation flows through wasmgc. Manual memory management
  is not exposed to user code. Stack allocation follows WASM conventions.
- **Continuation Semantics**: Delimited continuations MUST support multishot behavior.
  Captured continuations MUST be serializable to enable persistence and migration.
- **Code Generation**: Runtime-generated code MUST be validated before execution.
  Generated code has the same capabilities and restrictions as static code.
- **Error Handling**: Runtime errors MUST be catchable through the continuation
  mechanism. Uncaught errors MUST provide meaningful diagnostic information.

## Development Workflow

- **Testing**: All continuation and closure behavior MUST have corresponding tests.
  Tests MUST cover multishot scenarios and continuation interaction edge cases.
- **Documentation**: Public APIs MUST document continuation capture behavior and
  memory allocation characteristics.
- **Backwards Compatibility**: Changes to core semantics require a deprecation period.
  Breaking changes MUST be justified against the substrate mission.

## Governance

This constitution defines non-negotiable principles for Cantrip development. All
contributions MUST comply with these principles.

**Amendment Process**:
1. Proposed amendments MUST include rationale tied to the substrate mission
2. Amendments require documentation of impact on existing language implementations
3. Version increments follow semantic versioning (MAJOR.MINOR.PATCH)

**Compliance**:
- Pull requests MUST be reviewed for constitutional compliance
- Violations MUST be resolved before merge
- Complexity beyond the minimal core MUST be justified in writing

**Version**: 1.0.0 | **Ratified**: 2025-12-10 | **Last Amended**: 2025-12-10

# Clamo — Product Requirements Document

> Future requirements for Clamo, the minimal JSON-RPC 2.0 server library for Ruby.
>
> Current state: v1.0.0 — spec-compliant dispatch, arity validation, batch processing,
> optional parallelism, per-call configuration, zero runtime dependencies (~350 LOC).
>
> **15 requirements** across 5 tiers — 0 completed, 15 pending.

---

## Table of Contents

- [Tier 1 — Foundation](#tier-1--foundation)
- [Tier 2 — Observability & Lifecycle](#tier-2--observability--lifecycle)
- [Tier 3 — Multi-Object & Namespace](#tier-3--multi-object--namespace)
- [Tier 4 — Integration & Ecosystem](#tier-4--integration--ecosystem)
- [Tier 5 — Documentation & Examples](#tier-5--documentation--examples)
- [Dependency Graph](#dependency-graph)
- [Suggested Implementation Order](#suggested-implementation-order)
- [Design Principles](#design-principles)

---

## Tier 1 — Foundation

High-value, no-dependency features that unlock later tiers.

### 1.1 Method Metadata Caching

- [ ] Cache resolved `Method` objects and parameter signatures per service object
- [ ] Avoid repeated `public_method_defined?` / `.method()` reflection on every request
- [ ] Provide a registry API: `Clamo::Server.method_metadata(object, method_name)`
- [ ] Support cache invalidation (explicit `reset!` and optional TTL)

**Why:** Every dispatch currently reflects on the service object from scratch. Caching
method metadata improves throughput for high-frequency services and provides the
introspection foundation that Autodoc, Schemas, and Profiling require.

**Depends on:** None. Unlocks: Profiling (2.3), Auto-Prefixing (3.1), Schemas (4.3), Autodoc (4.4).

### 1.2 Method Allowlists / Denylists

- [ ] Allow restricting which methods are callable via `allow:` / `deny:` keyword options
- [ ] Support both per-call and per-object-registration configuration
- [ ] Deny takes precedence over allow when both are specified
- [ ] Return `-32601 Method not found` for denied methods (indistinguishable from non-existent)

**Why:** `public_method_defined?` prevents private-method access, but real services often
need finer control — exposing a subset of public methods, or hiding specific methods
without making them private. This is the most-requested security feature for production
JSON-RPC services.

**Depends on:** None. Unlocks: Auto-Prefixing (3.1).

### 1.3 Error Data Builder

- [ ] Provide a structured builder for the optional `data` field in JSON-RPC error responses
- [ ] Allow service methods to raise a Clamo-specific error class carrying structured data
- [ ] Serialize the data field into the `-32000 Server error` response automatically
- [ ] Preserve the existing behavior of never leaking raw exception details

**Why:** The JSON-RPC 2.0 spec defines an optional `data` field on error objects for
"additional information about the error." Currently Clamo strips all exception data for
security. Services need a safe, intentional way to attach structured error details
(validation errors, field-level messages) to responses.

**Depends on:** None. Unlocks: Schemas (4.3).

### 1.4 Context Injection

- [ ] Allow passing a `context:` keyword through dispatch that is forwarded to the service method
- [ ] Support both explicit argument injection and a thread-local accessor pattern
- [ ] Do not change the method signature contract for methods that don't need context

**Why:** Real-world services need request-scoped data (authenticated user, request ID,
tenant, locale) available inside dispatched methods. Without context injection, users must
resort to thread-locals or global state, both of which are error-prone and hard to test.
This is a prerequisite for meaningful Rack/Rails integration.

**Depends on:** None. Unlocks: Hooks (2.1), Rack Middleware (4.1), Rails Helpers (4.2).

---

## Tier 2 — Observability & Lifecycle

Lifecycle hooks that enable logging, profiling, and instrumentation.

### 2.1 Hooks (before/after dispatch)

- [ ] Re-introduce `before_dispatch` and `after_dispatch` hooks with improved design
- [ ] Support both global and per-call hook registration
- [ ] `before_dispatch` receives `(method, params, context)` — raise to halt
- [ ] `after_dispatch` receives `(method, params, result, duration)` on success
- [ ] `on_error` continues to handle the failure path
- [ ] Hooks must be composable (multiple hooks run in registration order)

**Why:** Hooks were added in v0.8.0 and removed in v0.10.0 because callers could wrap
`dispatch` directly. However, wrapping doesn't compose well for cross-cutting concerns
(auth, logging, metrics) especially in batch requests where individual method calls need
instrumentation. A hook-based approach is cleaner for multi-concern lifecycles.

**Depends on:** Context Injection (1.4) — hooks should receive context. Unlocks: Observability (2.2), Profiling (2.3).

### 2.2 Observability & Logging

- [ ] Provide a structured logging interface (not tied to any specific logger)
- [ ] Log at minimum: method name, params (redactable), duration, outcome (success/error)
- [ ] Support log-level filtering (debug/info/warn/error)
- [ ] Integrate with Hooks (2.1) so custom instrumentation is possible

**Why:** Production services need visibility into what Clamo is dispatching. A
logger-agnostic interface lets users plug in Rails.logger, $stdout, or structured logging
(e.g., Semantic Logger) without Clamo taking an opinion on the logging library.

**Depends on:** Hooks (2.1). Unlocks: Rails Helpers (4.2).

### 2.3 Profiling

- [ ] Measure and expose per-method dispatch duration
- [ ] Provide a simple profiling hook or middleware that collects timing data
- [ ] Support aggregation (min/max/avg/p99) for long-running services
- [ ] Keep profiling opt-in and zero-overhead when disabled

**Why:** Before optimizing, you need to measure. Profiling helps users identify slow
methods, arity-check overhead, and serialization costs in their JSON-RPC services.

**Depends on:** Hooks (2.1), Method Metadata Caching (1.1). Unlocks: None (leaf feature).

---

## Tier 3 — Multi-Object & Namespace

Support for composing multiple service objects into a single JSON-RPC endpoint.

### 3.1 Method Auto-Prefixing

- [ ] Map a service object to a method prefix: `object: MyAuth, prefix: "auth"` makes `auth.login` call `MyAuth.login`
- [ ] Support configurable separator (default: `"."`)
- [ ] Prefix is stripped before dispatch, so service methods keep clean names
- [ ] Prefixed methods appear in allowlists/denylists and metadata cache with their full name

**Why:** JSON-RPC services commonly use dotted method names to namespace operations
(e.g., `user.create`, `auth.login`). Without auto-prefixing, users must manually route
or name their Ruby methods with dots/underscores, which is unidiomatic.

**Depends on:** Method Metadata Caching (1.1), Method Allowlists/Denylists (1.2). Unlocks: Namespace Fusion (3.2).

### 3.2 Namespace Fusion (Multiple Objects)

- [ ] Accept an array or hash of `{ prefix: object }` pairs instead of a single `object:`
- [ ] Route each request to the correct service object by method prefix
- [ ] Batch requests may span multiple service objects
- [ ] Detect and reject duplicate method names across objects at registration time

**Why:** Non-trivial services split logic across multiple modules. Namespace fusion lets
users compose independently developed service objects into a single JSON-RPC endpoint
without a manual dispatch layer.

**Depends on:** Method Auto-Prefixing (3.1). Unlocks: Examples (5.1).

---

## Tier 4 — Integration & Ecosystem

Adapters and helpers for common Ruby frameworks and tools.

### 4.1 Rack Middleware / Helpers

- [ ] Provide `Clamo::Rack::Middleware` that reads the request body, dispatches, and writes the response
- [ ] Set correct `Content-Type: application/json` headers
- [ ] Handle HTTP method filtering (POST only by convention)
- [ ] Support mounting at a path prefix (e.g., `map "/rpc"`)
- [ ] Integrate with Context Injection (1.4) to pass Rack env as context

**Why:** Most Ruby JSON-RPC services run behind Rack (Puma, Falcon, etc.). A thin Rack
adapter eliminates the boilerplate of reading the body, calling `handle_json`, and writing
the response — which every user currently writes by hand.

**Depends on:** Context Injection (1.4). Unlocks: Rails Helpers (4.2), Examples (5.1).

### 4.2 Rails Helpers

- [ ] Provide a Rails controller concern or base controller for JSON-RPC endpoints
- [ ] Support Rails routing conventions (`post "/rpc", to: "jsonrpc#dispatch"`)
- [ ] Integrate with Rails.logger via Observability (2.2)
- [ ] Forward `current_user` / request context via Context Injection (1.4)

**Why:** Rails is the most common Ruby web framework. A first-class integration lowers
the barrier to adoption and ensures Clamo works well with Rails conventions (strong
parameters, CSRF, logging, etc.).

**Depends on:** Rack Middleware (4.1), Context Injection (1.4), Observability (2.2). Unlocks: Examples (5.1).

### 4.3 Schemas (Request/Response Validation)

- [ ] Allow declaring parameter schemas per method (types, required fields, constraints)
- [ ] Validate incoming params against schema before dispatch
- [ ] Return `-32602 Invalid params` with structured error data on schema violations
- [ ] Support JSON Schema or a lightweight DSL — evaluate both before choosing

**Why:** Arity validation catches wrong argument counts, but not wrong types or values.
Schema validation adds a declarative safety layer that catches malformed requests before
they reach service logic, improving reliability and API documentation.

**Depends on:** Method Metadata Caching (1.1), Error Data Builder (1.3). Unlocks: Autodoc (4.4).

### 4.4 Autodoc (Markdown Generation)

- [ ] Introspect service objects and generate method documentation automatically
- [ ] Include method name, parameters (with types from schemas if available), and description
- [ ] Output Markdown by default; support pluggable formatters
- [ ] Optionally serve documentation at a special JSON-RPC method (e.g., `rpc.describe`)

**Why:** JSON-RPC services lack the built-in discoverability of REST APIs (no URL
structure, no OpenAPI by convention). Autodoc makes services self-documenting, which is
especially valuable for MCP and LSP integrations where tool/method discovery matters.

**Depends on:** Method Metadata Caching (1.1), Schemas (4.3) — optional but enriches output. Unlocks: None (leaf feature).

---

## Tier 5 — Documentation & Examples

### 5.1 Usage Examples

- [ ] Basic Rack/Puma example (standalone JSON-RPC server)
- [ ] Rails integration example (controller + routes)
- [ ] MCP server example (JSON-RPC over stdio for AI tool integration)
- [ ] Multi-object namespace fusion example
- [ ] Error handling patterns (custom error data, logging)
- [ ] Testing patterns (using `JSONRPCTestHelpers`)

**Why:** The current README covers the API surface but lacks runnable examples for common
integration patterns. Examples are the fastest path to adoption.

**Depends on:** Rack Helpers (4.1), Rails Helpers (4.2), Namespace Fusion (3.2) — examples
should demonstrate the features they cover. Unlocks: None (leaf feature).

---

## Dependency Graph

```
Tier 1 — Foundation (no prerequisites)
│
├─ 1.1 Method Metadata Caching
├─ 1.2 Allowlists / Denylists
├─ 1.3 Error Data Builder
└─ 1.4 Context Injection
     │
     ▼
Tier 2 — Observability
│
├─ 2.1 Hooks ◄─────────── 1.4
├─ 2.2 Observability ◄─── 2.1
└─ 2.3 Profiling ◄──────── 2.1 + 1.1
     │
     ▼
Tier 3 — Namespace
│
├─ 3.1 Auto-Prefixing ◄── 1.1 + 1.2
└─ 3.2 Namespace Fusion ◄─ 3.1
     │
     ▼
Tier 4 — Integration
│
├─ 4.1 Rack Middleware ◄── 1.4
├─ 4.2 Rails Helpers ◄─── 4.1 + 2.2
├─ 4.3 Schemas ◄────────── 1.1 + 1.3
└─ 4.4 Autodoc ◄────────── 1.1 + (4.3)
     │
     ▼
Tier 5 — Documentation
│
└─ 5.1 Examples ◄───────── 4.1 + 4.2 + 3.2
```

---

## Suggested Implementation Order

Tiers define dependency depth, not strict sequence. Items within the same tier and
across tiers can be built in parallel when their prerequisites are met.

| Phase | Items | Rationale |
|-------|-------|-----------|
| 1 | 1.1, 1.2, 1.3, 1.4 | All foundation items have zero prerequisites — build in parallel |
| 2a | 2.1 Hooks | Requires 1.4; unblocks all observability work |
| 2b | 3.1 Auto-Prefixing | Requires 1.1 + 1.2; can run parallel with 2a |
| 2c | 4.1 Rack Middleware | Requires 1.4; can run parallel with 2a and 2b |
| 3 | 2.2, 2.3, 3.2, 4.3 | Second wave — each needs one or two phase-2 items |
| 4 | 4.2, 4.4 | Rails helpers and Autodoc — need broader foundation |
| 5 | 5.1 Examples | Write after the features they demonstrate exist |

---

## Design Principles

These principles carry forward from v1.0.0 and apply to all future work:

1. **Zero required dependencies** — new features must not add mandatory gems
2. **Opt-in complexity** — features are off by default; users enable what they need
3. **Spec compliance** — never deviate from JSON-RPC 2.0 behavior
4. **Security by default** — never leak internal details unless explicitly opted in
5. **Thread safety** — all mutable state must be snapshot or synchronized
6. **Minimal LOC** — resist abstraction until the third use case demands it

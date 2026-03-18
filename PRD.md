# Clamo — Product Requirements Document

> Future requirements for Clamo, the minimal JSON-RPC 2.0 server library for Ruby.
>
> Current state: v1.0.0 — spec-compliant dispatch, arity validation, batch processing,
> optional parallelism, per-call configuration, zero runtime dependencies (~350 LOC).
>
> **16 requirements** across 5 tiers — 0 completed, 16 pending.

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
introspection foundation that Service Discovery, Autodoc, Schemas, and Profiling require.

**Depends on:** None. Unlocks: Service Discovery (1.5), Profiling (2.3), Auto-Prefixing (3.1), Schemas (4.3), Autodoc (4.4).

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

- [ ] Provide a `Clamo::Error` exception class carrying `code`, `message`, and `data` fields
- [ ] Allow service methods to `raise Clamo::Error.new(code: -32001, message: "Not found", data: {id: 42})`
- [ ] Serialize the error fields into the JSON-RPC error response automatically
- [ ] Support the optional `data` field for structured error details (validation errors, field-level messages)
- [ ] Preserve the existing behavior of never leaking raw exception details for non-Clamo exceptions

**Why:** The JSON-RPC 2.0 spec defines an optional `data` field on error objects for
"additional information about the error." Currently Clamo strips all exception data for
security. Services need a safe, intentional way to attach structured error details
to responses. A dedicated exception class is the simplest path: raise it to send
structured errors, raise anything else and Clamo strips it as before.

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

### 1.5 Service Discovery

- [ ] Provide a built-in `rpc.discover` JSON-RPC method that returns available methods and their signatures
- [ ] For each method, report: name, parameter names, parameter kinds (required/optional/keyword/splat)
- [ ] Respect allowlists/denylists (1.2) — only discover callable methods
- [ ] Enrich output with schema information when Schemas (4.3) are available
- [ ] Reserve the `rpc.*` namespace for system methods (per JSON-RPC 2.0 spec recommendation)

**Why:** JSON-RPC has no built-in discoverability. MCP and LSP both rely on method
enumeration for tool/capability discovery. A runtime `rpc.discover` method makes Clamo
services self-describing without external documentation. This is distinct from Autodoc
(4.4), which generates static Markdown — Service Discovery is a live, queryable API.

**Depends on:** Method Metadata Caching (1.1). Unlocks: MCP Adapter (4.5), Autodoc (4.4).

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

Adapters and helpers for common Ruby frameworks and protocols.

### 4.1 Rack Middleware / Helpers

- [ ] Provide `Clamo::Rack::Middleware` that reads the request body, dispatches, and writes the response
- [ ] Set correct `Content-Type: application/json` headers
- [ ] Handle HTTP method filtering (POST only by convention)
- [ ] Support mounting at a path prefix (e.g., `map "/rpc"`)
- [ ] Integrate with Context Injection (1.4) to pass Rack env as context

**Why:** Most Ruby JSON-RPC services run behind Rack (Puma, Falcon, etc.). A thin Rack
adapter eliminates the boilerplate of reading the body, calling `handle_json`, and writing
the response — which every user currently writes by hand. This is ~30 LOC and immediately
doubles the addressable user base.

**Depends on:** Context Injection (1.4). Unlocks: Rails Helpers (4.2), MCP Adapter (4.5), Examples (5.1).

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
- [ ] Complement Service Discovery (1.5) — Autodoc generates static docs, `rpc.discover` is runtime

**Why:** JSON-RPC services lack the built-in discoverability of REST APIs (no URL
structure, no OpenAPI by convention). Autodoc makes services self-documenting, which is
especially valuable for developer onboarding and API reference generation.

**Depends on:** Method Metadata Caching (1.1), Service Discovery (1.5), Schemas (4.3) — optional but enriches output. Unlocks: None (leaf feature).

### 4.5 MCP Server Adapter

- [ ] Provide `Clamo::MCP` adapter for the Model Context Protocol (JSON-RPC 2.0 over stdio/SSE)
- [ ] Handle MCP lifecycle methods: `initialize`, `tools/list`, `tools/call`
- [ ] Map Ruby service methods to MCP tool definitions using Service Discovery (1.5)
- [ ] Support stdio transport (for CLI tools and AI IDE integrations)
- [ ] Support SSE transport (for web-based MCP clients)
- [ ] Consider shipping as a separate gem (`clamo-mcp`) to keep the core dependency-free

**Why:** MCP (Model Context Protocol) is the emerging standard for AI tool integration,
used by Claude, Cursor, Windsurf, and other AI-powered development tools. MCP uses
JSON-RPC 2.0 as its transport layer — Clamo already speaks the protocol. An MCP adapter
makes Clamo the fastest path to building Ruby MCP servers, positioning the library at the
center of the AI tooling ecosystem.

**Depends on:** Service Discovery (1.5), Rack Middleware (4.1) — for SSE transport. Unlocks: Examples (5.1).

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

**Depends on:** Rack Helpers (4.1), Rails Helpers (4.2), MCP Adapter (4.5), Namespace
Fusion (3.2) — examples should demonstrate the features they cover. Unlocks: None (leaf feature).

---

## Dependency Graph

```
Depth 0 ─ no prerequisites (build in parallel)
  1.1 Method Metadata Caching
  1.2 Allowlists / Denylists
  1.3 Error Data Builder
  1.4 Context Injection

Depth 1 ─ needs one or more Depth-0 items (build in parallel)
  1.5 Service Discovery    ◄── 1.1
  2.1 Hooks                ◄── 1.4
  3.1 Auto-Prefixing       ◄── 1.1 + 1.2
  4.1 Rack Middleware       ◄── 1.4
  4.3 Schemas              ◄── 1.1 + 1.3

Depth 2 ─ needs one or more Depth-1 items
  2.2 Observability        ◄── 2.1
  2.3 Profiling            ◄── 2.1 + 1.1
  3.2 Namespace Fusion     ◄── 3.1
  4.4 Autodoc              ◄── 1.1 + 1.5 + (4.3)
  4.5 MCP Adapter          ◄── 1.5 + 4.1

Depth 3
  4.2 Rails Helpers        ◄── 4.1 + 2.2

Depth 4
  5.1 Examples             ◄── 4.1 + 4.2 + 4.5 + 3.2
```

---

## Suggested Implementation Order

Phases map directly to the dependency graph depths. Items within each phase can
be built in parallel — they share no mutual dependencies. The **Value** column
indicates adoption impact: how much each feature expands real-world usability.

| Phase | Items | Prerequisites | Value |
|-------|-------|---------------|-------|
| 1 | 1.3 Error Data Builder | None | Critical — unblocks structured error responses |
| 1 | 1.4 Context Injection | None | Critical — unblocks Rack/Rails/hooks |
| 1 | 1.2 Allowlists / Denylists | None | High — production security requirement |
| 1 | 1.1 Method Metadata Caching | None | High — foundation for introspection features |
| 2 | 4.1 Rack Middleware | 1.4 | Critical — trivial effort, doubles user base |
| 2 | 1.5 Service Discovery | 1.1 | High — MCP readiness, runtime introspection |
| 2 | 2.1 Hooks | 1.4 | High — enables observability stack |
| 2 | 3.1 Auto-Prefixing | 1.1, 1.2 | Medium — namespace support |
| 2 | 4.3 Schemas | 1.1, 1.3 | Medium — type validation |
| 3 | 4.5 MCP Adapter | 1.5, 4.1 | High — strategic AI ecosystem positioning |
| 3 | 2.2 Observability | 2.1 | Medium — production logging |
| 3 | 2.3 Profiling | 2.1, 1.1 | Low — optimization tool |
| 3 | 3.2 Namespace Fusion | 3.1 | Medium — multi-service composition |
| 3 | 4.4 Autodoc | 1.1, 1.5, (4.3) | Low — static docs generation |
| 4 | 4.2 Rails Helpers | 4.1, 2.2 | Medium — Rails adoption |
| 5 | 5.1 Examples | 4.1, 4.2, 4.5, 3.2 | High — adoption accelerator |

---

## Design Principles

These principles carry forward from v1.0.0 and apply to all future work:

1. **Zero required dependencies** — new features must not add mandatory gems
2. **Opt-in complexity** — features are off by default; users enable what they need
3. **Spec compliance** — never deviate from JSON-RPC 2.0 behavior
4. **Security by default** — never leak internal details unless explicitly opted in
5. **Thread safety** — all mutable state must be snapshot or synchronized
6. **Minimal LOC** — resist abstraction until the third use case demands it

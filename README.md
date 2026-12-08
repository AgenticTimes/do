[English](README.md) | [简体中文](README.zh-CN.md)

# do

A lazy dependency-injection container for MoonBit, modeled after Go's [samber/do](https://github.com/samber/do): services are built on demand, built exactly once, dependencies resolve at construction time, and shutdown hooks run in reverse order.

Built on `moonbitlang/core` only — no reflection, no FFI, portable across backends (native / wasm / js).

## How it differs from samber/do

samber/do resolves services by reflecting over type parameters (`Invoke[T]()`); MoonBit has no runtime reflection, so services are addressed by an explicit typed `Key[T]` handle — one top-level constant per service, everything else feels the same.

| samber/do | AgenticTimes/do |
|---|---|
| `do.Provide(inj, name, fn)` | `scope.provide(key, make)` |
| `do.Invoke[T](inj)` | `scope.get(key)` |
| `do.Shutdown(inj)` | `scope.shutdown()` |
| `Service.Shutdowner` interface | `provide_with_shutdown(key, make, hook)` |
| locate by type (reflection) | locate by explicit `Key[T]` |

## Install

```bash
moon add AgenticTimes/do
```

Import it in `moon.pkg` (the default alias is `@do`):

```json
import {
  "AgenticTimes/do",
}
```

## Usage

```moonbit
// 1. Declare one typed key per service (top-level constants).
let db_key : @do.Key[Db] = @do.Key::new("db")
let repo_key : @do.Key[Repo] = @do.Key::new("repo")

// 2. Register lazy providers; dependencies resolve through the same scope.
let scope = @do.Scope::new()
scope.provide(db_key, _ => Db::open("sqlite::memory:"))
scope.provide_with_shutdown(repo_key, scope => Repo::new(scope.get(db_key)), repo =>
  repo.close())

// 3. The first get builds and memoizes; later gets return the same instance.
let repo = scope.get(repo_key)

// 4. Graceful shutdown: hooks of built services run newest-first; failures
//    are collected instead of aborting the rest.
let failures : Array[(String, @do.ServiceError)] = scope.shutdown()
```

Error handling: `Scope::get` may raise `@do.ServiceError` (`NotProvided` / `Cyclic`) or propagate whatever the provider raised. Consumers destructure it with `is` patterns:

```moonbit
try {
  let db = scope.get(db_key)
  use_db(db)
} catch {
  error =>
    if error is @do.ServiceError::NotProvided(name) {
      panic("missing service: \{name}")
    } else if error is @do.ServiceError::Cyclic(name) {
      panic("dependency cycle at: \{name}")
    }
}
```

## Semantics

- **Lazy + once**: a provider runs on the first `get`; the instance is memoized inside its `Key[T]`. A failing provider leaves no state behind, so the next `get` retries.
- **Cycles**: resolving a key that is still building raises `Cyclic` instead of looping forever.
- **Shutdown order**: hooks run in reverse completion order; never-built services are skipped. Hook failures do not stop the rest — they come back as an `Array[(String, ServiceError)]`.
- **Threading**: the container is not thread-safe. Share one scope per async event loop (e.g. a `moonbitlang/core/async` HTTP server) and never await inside a provider — build the dependency graph eagerly at boot instead.

## Development

```bash
moon test                # 7 cases: memoization, injection, cycle detection, retry, shutdown order and failure collection
moon publish --dry-run   # validate before publishing
```

MIT License.

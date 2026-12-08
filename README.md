[English](README.md) | [简体中文](README.zh-CN.md)

# do

A lazy dependency-injection container for MoonBit, modeled after Go's [samber/do](https://github.com/samber/do): services are built on demand, built exactly once, dependencies resolve at construction time, and shutdown hooks run in reverse order.

Built on `moonbitlang/core` only — no reflection, no FFI, portable across backends (native / wasm / js).

## Why keys exist

samber/do finds services by *type*: `do.Provide(injector, NewUserStore)` and `do.Invoke[*Greeter](injector)` both rely on `reflect` to turn the constructor's return type into a runtime service name. MoonBit generics are erased at runtime — there is no `reflect.TypeOf` to index services with. The explicit typed `Key[T]` handle **is** the stand-in for that reflection: one constant per service, declared once.

Everything else maps 1:1:

| samber/do | AgenticTimes/do |
|---|---|
| `injector := do.New()` | `let scope = @do.Scope::new()` |
| `do.Provide(injector, NewUserStore)` | `scope.provide(store_key, ...)` |
| `do.MustInvoke[UserStore](i)` inside a provider | `scope.get(store_key)` inside a provider |
| `do.Invoke[*Greeter](injector)` | `scope.get(greeter_key)` |
| `do.Shutdown(injector)` | `scope.shutdown()` |
| `Service.Shutdowner` interface | `provide_with_shutdown(key, make, hook)` |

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

The samber/do README example (user store + greeter), ported line by line:

```moonbit
// --- services ---
struct MemoryUserStore {}

fn MemoryUserStore::get_name(_self : MemoryUserStore, _id : Int) -> String {
  "Alice"
}

struct Greeter {
  store : MemoryUserStore
}

fn Greeter::greet(self : Greeter, id : Int) -> String {
  "Hello, " + self.store.get_name(id)
}

// --- keys: one per service, declared once (this is what reflection hides) ---
let store_key : @do.Key[MemoryUserStore] = @do.Key::new("user_store")
let greeter_key : @do.Key[Greeter] = @do.Key::new("greeter")

// --- wiring ---
let scope = @do.Scope::new()
scope.provide(store_key, _ => MemoryUserStore::{})
// this line is our `do.MustInvoke[UserStore](i)`
scope.provide(greeter_key, scope => Greeter::{ store: scope.get(store_key) })

// --- resolve (our `do.Invoke[*Greeter](injector)`) ---
let greeter = scope.get(greeter_key)
println(greeter.greet(1)) // Hello, Alice
```

Graceful shutdown — hooks of built services run newest-first; failures are collected instead of aborting the rest:

```moonbit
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
- **Keys are the identity**: the memoized instance lives in the `Key` value, so sharing a `Key` shares its instance, even across scopes. Declare one key per service and one scope per process.
- **Shutdown order**: hooks run in reverse completion order; never-built services are skipped. Hook failures do not stop the rest — they come back as an `Array[(String, ServiceError)]`.
- **Threading**: the container is not thread-safe. Share one scope per async event loop (e.g. a `moonbitlang/core/async` HTTP server) and never await inside a provider — build the dependency graph eagerly at boot instead.

## Development

```bash
moon test                # 8 cases: memoization, injection, cycle detection, retry, key identity, shutdown order and failure collection
moon publish --dry-run   # validate before publishing
```

MIT License.

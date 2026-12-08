[English](README.md) | [简体中文](README.zh-CN.md)

# do

A lazy dependency-injection container for MoonBit, modeled after Go's [samber/do](https://github.com/samber/do): services are built on demand, built exactly once, dependencies resolve at construction time, and shutdown hooks run in reverse order.

Built on `moonbitlang/core` only — no reflection, no FFI, portable across backends (native / wasm / js).

## Where the key went

samber/do finds services by *type*: `reflect` turns the constructor's return type into a runtime service name. MoonBit generics are erased at runtime — no `reflect.TypeOf`, no macros — so **some** runtime value must carry the type; it cannot be wished away.

What `do` does instead is make that value invisible:

- `provide` **returns** the typed key; `T` is inferred from your provider, so you never write `Key[T]` or construct one.
- The entry-point service needs no key variable at all — `build` returns the service itself.

| samber/do | AgenticTimes/do |
|---|---|
| `injector := do.New()` | `let scope = @do.Scope::new()` |
| `do.Provide(injector, NewUserStore)` | `let store = scope.provide(_ => ...)` |
| `do.MustInvoke[UserStore](i)` inside a provider | `scope.get(store)` inside a provider |
| `do.Invoke[*Greeter](injector)` | `scope.build("greeter", ...)` |
| `do.Shutdown(injector)` | `scope.shutdown()` |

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

// --- wiring: provide returns the handle, T inferred from the provider ---
// names are optional diagnostics; omit them and services get auto-named
let scope = @do.Scope::new()
let store = scope.provide(_ => MemoryUserStore::{})

// `scope.get(store)` inside a provider is our do.MustInvoke[UserStore](i).
// build = register + resolve now: the entry service never touches a key.
let greeter = scope.build(scope => Greeter::{ store: scope.get(store) })
println(greeter.greet(1)) // Hello, Alice

// --- graceful shutdown: hooks registered via shutdown=..., newest first ---
let failures : Array[(String, @do.ServiceError)] = scope.shutdown()
```

A provider with a cleanup hook:

```moonbit
let db_key = scope.provide(_ => Db::open("sqlite::memory:"), name="db", shutdown=db => {
  db.close()
})
```

Error handling: `Scope::get` / `Scope::build` may raise `@do.ServiceError` (`NotProvided` / `Cyclic`) or propagate whatever the provider raised. Consumers destructure it with `is` patterns:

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

- **Lazy + once**: a provider runs on the first `get`/`build`; the instance is memoized inside its key. A failing provider leaves no state behind, so the next resolve retries.
- **Cycles**: resolving a key that is still building raises `Cyclic` instead of looping forever.
- **Keys are the identity**: the memoized instance lives in the `Key` value, so sharing a key shares its instance, even across scopes. Keep keys inside one scope's wiring graph.
- **Names are optional diagnostics**: pass `name="db"` when you want `Cyclic("db")`-style errors instead of auto-generated `svc#N`.
- **Shutdown order**: hooks run in reverse completion order; never-built services are skipped. Hook failures do not stop the rest — they come back as an `Array[(String, ServiceError)]`.
- **Threading**: the container is not thread-safe. Share one scope per async event loop (e.g. a `moonbitlang/core/async` HTTP server) and never await inside a provider — build the dependency graph eagerly at boot instead.

## Development

```bash
moon test                # 9 cases: memoization, injection, build, cycle detection, retry, key identity, shutdown order and failure collection
moon publish --dry-run   # validate before publishing
```

MIT License.

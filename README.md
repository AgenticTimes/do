[English](README.md) | [简体中文](README.zh-CN.md)

# do

A lazy dependency-injection container for MoonBit, modeled after Go's [samber/do](https://github.com/samber/do): services are built on demand, built exactly once, dependencies resolve at construction time, and shutdown hooks run in reverse order.

Built on `moonbitlang/core` only — no reflection, no FFI, portable across backends (native / wasm / js).

## Where the key went — and the trade you cannot escape

samber/do finds services by *type*: `reflect` turns the constructor's return type into a runtime service name. MoonBit generics are erased at runtime — no `reflect.TypeOf`, no macros — so **some** runtime value must carry the type. Since that value has to live somewhere, one of three properties must go:

| wiring style | globals? | threading? | lazy resolve anywhere? |
|---|---|---|---|
| keys as top-level constants (`Key::new` + `register`) | yes | no | yes |
| keys returned by `provide`, threaded through signatures | no | yes | yes |
| **keys as locals inside `boot()` — the scope never escapes** | no | no | no (consumers get plain values) |

Go gets all three from reflection; in MoonBit you pick two. For most apps the third row is the sweet spot, and it is exactly how `samber/do` apps end up anyway — wiring in `main`, values flowing outward.

## Install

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

The samber/do README example (user store + greeter), ported line by line —
wiring is a `boot` function whose keys are **locals**; consumers receive
plain values and the container never escapes:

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

struct App {
  greeter : Greeter
}

// --- wiring: keys are locals, no globals, no threading ---
fn boot() -> (App, @do.Scope) {
  let scope = @do.Scope::new()
  let store = scope.provide(_ => MemoryUserStore::{})
  // `scope.get(store)` inside a provider is our do.MustInvoke[UserStore](i)
  let greeter = scope.build(_ => Greeter::{ store: scope.get(store) })
  ({ greeter, }, scope)
}

fn main {
  let (app, scope) = boot()
  println(app.greeter.greet(1)) // Hello, Alice
  let failures : Array[(String, @do.ServiceError)] = scope.shutdown()
  // ...
}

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

// Tests live in a black-box test package: they exercise exactly the API
// consumers will see, qualified as @do.

///|
/// Renders "ok" when `run` succeeds, or the raised error as text.
fn describe(run : () -> Unit raise) -> String {
  try {
    run()
    "ok"
  } catch {
    error =>
      // Real consumers extract fields by pattern matching on the suberror.
      if error is @do.ServiceError::NotProvided(name) {
        "NotProvided(\{name})"
      } else if error is @do.ServiceError::Cyclic(name) {
        "Cyclic(\{name})"
      } else if error is Kaboom(message) {
        "Kaboom(\{message})"
      } else {
        error.to_string()
      }
  }
}

///|
#derive(Debug)
suberror Boom {
  Kaboom(String)
}

///|
struct Counter {
  mut n : Int32
}

///|
struct Db {
  url : String
}

///|
struct Repo {
  db : Db
}

///|
struct Handle {
  tag : String
}

///|
test "get builds once and memoizes" {
  let scope = @do.Scope::new()
  let builds : Array[Int32] = [0]
  let key = scope.provide(_ => {
    builds[0] += 1
    { n: 41, }
  })
  let a = scope.get(key)
  let b = scope.get(key)
  a.n += 1
  inspect("\{a.n} \{b.n} \{builds[0]}", content="42 42 1")
}

///|
test "resolves dependency chains through the scope" {
  let scope = @do.Scope::new()
  let db_key = scope.provide(_ => { url: "sqlite::memory:", })
  let repo_key = scope.provide(scope => { db: scope.get(db_key), })
  inspect(scope.get(repo_key).db.url, content="sqlite::memory:")
}

///|
test "build registers and resolves right away" {
  let scope = @do.Scope::new()
  let db_key = scope.provide(_ => { url: "sqlite::memory:", })
  let repo = scope.build(scope => { db: scope.get(db_key), })
  inspect(repo.db.url, content="sqlite::memory:")
}

///|
test "raises NotProvided when a scope has no provider for the key" {
  let s1 = @do.Scope::new()
  let s2 = @do.Scope::new()
  let ghost = s1.provide(_ => { url: "x", }, name="ghost")
  inspect(describe(() => ignore(s2.get(ghost))), content="NotProvided(ghost)")
}

///|
test "raises Cyclic on circular dependencies" {
  let scope = @do.Scope::new()
  let cell : Array[@do.Key[Counter]] = []
  let a_key = scope.provide(
    scope => {
      ignore(scope.get(cell[0]))
      { n: 1, }
    },
    name="a",
  )
  cell.push(a_key)
  inspect(describe(() => ignore(scope.get(a_key))), content="Cyclic(a)")
}

///|
test "a failed provider can be retried" {
  let scope = @do.Scope::new()
  let attempts : Array[Int32] = [0]
  let key = scope.provide(_ => {
    attempts[0] += 1
    if attempts[0] < 2 {
      raise Kaboom("first try fails")
    }
    { n: 7, }
  })
  inspect(
    describe(() => ignore(scope.get(key))),
    content="Kaboom(first try fails)",
  )
  inspect(scope.get(key).n, content="7")
}

///|
test "shutdown runs built services newest-first and skips unbuilt ones" {
  let scope = @do.Scope::new()
  let mut ran = ""
  let a_key = scope.provide(_ => { tag: "A", }, name="a", shutdown=fn(
    h : Handle,
  ) {
    ran = "\{ran}shutdown-\{h.tag},"
  })
  let b_key = scope.provide(_ => { tag: "B", }, name="b", shutdown=fn(
    h : Handle,
  ) {
    ran = "\{ran}shutdown-\{h.tag},"
  })
  let _ = scope.provide(_ => { tag: "N", }, name="never", shutdown=fn(
    _h : Handle,
  ) {
    ran = "\{ran}shutdown-N,"
  })
  ignore(scope.get(a_key))
  ignore(scope.get(b_key))
  let failures = scope.shutdown()
  inspect(ran, content="shutdown-B,shutdown-A,")
  inspect(failures.length(), content="0")
}

///|
test "shutdown collects hook failures but still runs remaining hooks" {
  let scope = @do.Scope::new()
  let ran : Array[String] = []
  let bad_key = scope.provide(_ => { tag: "BAD", }, name="bad", shutdown=_h => {
    raise Kaboom("hook exploded")
  })
  let good_key = scope.provide(_ => { tag: "GOOD", }, name="good", shutdown=fn(
    h : Handle,
  ) {
    ran.push(h.tag)
  })
  ignore(scope.get(bad_key))
  ignore(scope.get(good_key))
  let failures = scope.shutdown()
  let mut joined = ""
  for tag in ran {
    joined = "\{joined}\{tag},"
  }
  inspect(joined, content="GOOD,")
  inspect(failures.length(), content="1")
  inspect(failures[0].0, content="bad")
}

///|
test "the memoized instance lives in the key, not the scope" {
  let s1 = @do.Scope::new()
  let key = s1.provide(_ => { n: 41, })
  ignore(s1.get(key))
  let s2 = @do.Scope::new()
  // Same key, different scope: returns s1's instance. Share keys only
  // within one scope's wiring graph.
  inspect(s2.get(key).n, content="41")
}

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
test "get builds once and memoizes" {
  let scope = @do.Scope::new()
  let builds : Array[Int32] = [0]
  let key : @do.Key[Counter] = @do.Key::new("counter")
  scope.provide(key, _ => {
    builds[0] += 1
    { n: 41, }
  })
  let a = scope.get(key)
  let b = scope.get(key)
  a.n += 1
  inspect("\{a.n} \{b.n} \{builds[0]}", content="42 42 1")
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
test "resolves dependency chains through the scope" {
  let scope = @do.Scope::new()
  let db_key : @do.Key[Db] = @do.Key::new("db")
  let repo_key : @do.Key[Repo] = @do.Key::new("repo")
  scope.provide(db_key, _ => { url: "sqlite::memory:", })
  scope.provide(repo_key, scope => { db: scope.get(db_key), })
  inspect(scope.get(repo_key).db.url, content="sqlite::memory:")
}

///|
test "raises NotProvided for unknown keys" {
  let scope = @do.Scope::new()
  let ghost : @do.Key[Db] = @do.Key::new("ghost")
  inspect(
    describe(() => ignore(scope.get(ghost))),
    content="NotProvided(ghost)",
  )
}

///|
test "raises Cyclic on circular dependencies" {
  let scope = @do.Scope::new()
  let a_key : @do.Key[Db] = @do.Key::new("a")
  let b_key : @do.Key[Repo] = @do.Key::new("b")
  scope.provide(a_key, scope => {
    ignore(scope.get(b_key))
    { url: "a", }
  })
  scope.provide(b_key, scope => {
    ignore(scope.get(a_key))
    { db: { url: "x", }, }
  })
  inspect(describe(() => ignore(scope.get(a_key))), content="Cyclic(a)")
}

///|
test "a failed provider can be retried" {
  let scope = @do.Scope::new()
  let attempts : Array[Int32] = [0]
  let key : @do.Key[Counter] = @do.Key::new("flaky")
  scope.provide(key, _ => {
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
struct Handle {
  tag : String
}

///|
test "shutdown runs built services newest-first and skips unbuilt ones" {
  let scope = @do.Scope::new()
  let mut ran = ""
  let a_key : @do.Key[Handle] = @do.Key::new("a")
  let b_key : @do.Key[Handle] = @do.Key::new("b")
  let never_key : @do.Key[Handle] = @do.Key::new("never")
  scope.provide_with_shutdown(a_key, _ => { tag: "A", }, h => {
    ran = "\{ran}shutdown-\{h.tag},"
  })
  scope.provide_with_shutdown(b_key, _ => { tag: "B", }, h => {
    ran = "\{ran}shutdown-\{h.tag},"
  })
  scope.provide_with_shutdown(never_key, _ => { tag: "N", }, _h => {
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
  let bad_key : @do.Key[Handle] = @do.Key::new("bad")
  let good_key : @do.Key[Handle] = @do.Key::new("good")
  scope.provide_with_shutdown(bad_key, _ => { tag: "BAD", }, _h => {
    raise Kaboom("hook exploded")
  })
  scope.provide_with_shutdown(good_key, _ => { tag: "GOOD", }, h => {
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
  let key : @do.Key[Counter] = @do.Key::new("shared")
  let s1 = @do.Scope::new()
  let s2 = @do.Scope::new()
  s1.provide(key, _ => { n: 41, })
  ignore(s1.get(key))
  // Same Key, different scope: returns s1's instance without even needing
  // a provider registered in s2. Share keys only within one scope graph.
  inspect(s2.get(key).n, content="41")
}

// do: a tiny lazy service container inspired by Go's samber/do.
//
// samber/do locates services by type through runtime reflection; MoonBit
// generics are erased at runtime, so the typed `Key[T]` handle returned by
// [Scope::provide] plays that role — it is the type's only runtime footprint.
// The memoized instance lives inside the key, while the scope keeps only
// erased initializer closures and lifecycle bookkeeping. No reflection, no
// FFI; portable across backends.

///|
/// Errors reported by [Scope::get] and [Scope::shutdown].
///
/// * `NotProvided`: nothing was registered under this key in this scope.
/// * `Cyclic`: a service tried to resolve itself, directly or through a
///   dependency chain.
/// * `ShutdownFailed`: a shutdown hook failed; remaining hooks still run.
#derive(Debug)
pub suberror ServiceError {
  NotProvided(String)
  Cyclic(String)
  ShutdownFailed(String, String)
}

///|
/// Typed handle to a service, created by [Scope::provide]. The key owns the
/// memoized instance: sharing a `Key` shares its instance, even across
/// scopes — keep keys inside one scope's wiring graph.
pub struct Key[T] {
  priv name : String
  priv mut instance : T?
}

///|
/// The service's registered name, for logs and error messages.
pub fn[T] Key::name(self : Key[T]) -> String {
  self.name
}

///|
/// Auto-names for anonymous services, so error messages can still point at
/// something. Pure diagnostics — not part of container semantics.
let anon_counter : Array[Int32] = [0]

///|
/// A lazy service container in the spirit of Go's samber/do.
///
/// * Providers run at most once, on first [Scope::get].
/// * Providers resolve dependencies through the same scope.
/// * Re-entering a building service raises `Cyclic`.
/// * [Scope::shutdown] runs hooks of built services, newest first.
///
/// Not thread-safe: share one scope per async event loop, and never await
/// inside a provider — build the dependency graph eagerly at boot instead.
pub struct Scope {
  /// Names of providers currently running — the cycle detector behind
  /// `Cyclic` errors. A finished service is only tracked by its key's
  /// memoized instance; there is no separate "ready" state.
  priv building : @hashset.HashSet[String]
  /// Erased providers: each closure runs `make` and stashes the instance
  /// into its key, because a String-keyed map cannot carry the result type
  /// `T` itself.
  priv inits : @hashmap.HashMap[String, (Scope) -> Unit raise]
  /// Shutdown hooks registered through the `shutdown~` argument of
  /// [Scope::provide].
  priv hooks : @hashmap.HashMap[String, () -> Unit raise]
  /// Service names in completion order; [Scope::shutdown] walks this
  /// backwards, so dependencies always shut down after their dependents.
  priv order : Array[String]
}

///|
pub fn Scope::new() -> Scope {
  {
    building: @hashset.HashSet([]),
    inits: @hashmap.HashMap([]),
    hooks: @hashmap.HashMap([]),
    order: [],
  }
}

///|
/// Register a lazy provider and get back the typed handle for
/// resolving it with [Scope::get]. `T` is inferred from the provider, so no
/// key declaration is needed:
///
/// ```mbt skip
/// let store_key = scope.provide("store", _ => MemoryStore::{ })
/// ```
///
/// Nothing runs until the first [Scope::get]. Re-registering the same name
/// silently replaces the provider while the service has not been built yet.
///
/// The name is optional diagnostics: it shows up in error messages and
/// shutdown failures. Omit it and the service is auto-named `svc#N`.
///
/// Pass `shutdown=` to register a cleanup hook. Hooks of built services run
/// in reverse completion order when [Scope::shutdown] is called; the hook
/// is skipped if the service was never resolved.
pub fn[T] Scope::provide(
  self : Scope,
  make : (Scope) -> T raise,
  name? : String,
  shutdown? : (T) -> Unit raise,
) -> Key[T] {
  let name = match name {
    Some(name) => name
    None => {
      anon_counter[0] += 1
      "svc#\{anon_counter[0]}"
    }
  }
  let key : Key[T] = { name, instance: None, }
  self.inits.set(name, scope => {
    let instance = make(scope)
    key.instance = Some(instance)
  })
  match shutdown {
    Some(hook) =>
      self.hooks.set(name, () => {
        match key.instance {
          Some(instance) => hook(instance)
          None => ()
        }
      })
    None => ()
  }
  key
}

///|
/// Resolve `key`, running its provider on first use. Inside a provider,
/// dependencies are resolved through the same scope:
/// `Repo::{ db: scope.get(db_key) }`.
///
/// Raises `NotProvided` when this scope has no provider for the key and no
/// memoized instance exists, `Cyclic` when resolution re-enters a service
/// that is still building, and otherwise propagates whatever the provider
/// raised. A failed provider leaves no state behind, so the next
/// [Scope::get] retries it.
pub fn[T] Scope::get(self : Scope, key : Key[T]) -> T raise {
  // Cycle guard first: while `key` is building, any re-entry is a loop.
  if self.building.contains(key.name) {
    raise Cyclic(key.name)
  }
  // Memoized? Instance lives in the key, so this is the whole fast path.
  if key.instance is Some(instance) {
    return instance
  }
  let init = match self.inits.get(key.name) {
    Some(init) => init
    None => raise NotProvided(key.name)
  }
  self.building.insert(key.name)
  // Clear the marker on every exit — success, provider failure, or the
  // internal abort — so later resolves never see a phantom cycle.
  defer self.building.remove(key.name)
  init(self)
  self.order.push(key.name)
  match key.instance {
    Some(instance) => instance
    // Unreachable: the registered closure above always stashes the
    // instance. Reaching this abort means a bug in do itself.
    None =>
      abort("do: internal error: provider for '\{key.name}' built nothing")
  }
}

///|
/// Register a provider under `name` and resolve it immediately, returning
/// the service itself instead of its key. This is the terminal step of a
/// wiring graph — the counterpart of `do.Invoke[T](injector)` — so the
/// entry-point service never needs a key variable at all.
pub fn[T] Scope::build(
  self : Scope,
  make : (Scope) -> T raise,
  name? : String,
  shutdown? : (T) -> Unit raise,
) -> T raise {
  let key = match (name, shutdown) {
    (Some(n), Some(hook)) => self.provide(make, name=n, shutdown=hook)
    (Some(n), None) => self.provide(make, name=n)
    (None, Some(hook)) => self.provide(make, shutdown=hook)
    (None, None) => self.provide(make)
  }
  self.get(key)
}

///|
/// Run the shutdown hooks of every built service, newest first. Every hook
/// runs even when others fail; hook failures are returned instead of raised
/// so cleanup always completes. Services that were never resolved are
/// skipped, and a second [Scope::shutdown] is a no-op.
pub fn Scope::shutdown(self : Scope) -> Array[(String, ServiceError)] {
  let failures : Array[(String, ServiceError)] = []
  for i = self.order.length() - 1; i >= 0; i = i - 1 {
    let name = self.order[i]
    match self.hooks.get(name) {
      Some(hook) =>
        hook() catch {
          error =>
            failures.push((name, ShutdownFailed(name, error.to_string())))
        }
      None => ()
    }
  }
  self.order.clear()
  failures
}

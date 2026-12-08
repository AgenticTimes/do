// di: a tiny lazy service container inspired by Go's samber/do.
//
// samber/do keys services via reflection over type parameters; MoonBit has no
// runtime reflection, so services are keyed by explicit typed `Key[T]`
// handles. The memoized instance lives inside the key, while the scope keeps
// only erased initializer closures and lifecycle bookkeeping — the whole
// library is reflection-free and portable across backends.

///|
/// Errors reported by [Scope::get] and [Scope::shutdown].
///
/// * `NotProvided`: nothing was registered under the key.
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
/// Typed handle to a service slot. Declare one per service, ideally as a
/// top-level constant: `let db_key : @do.Key[Db] = @do.Key::new("db")`.
///
/// The key also owns the memoized instance: sharing a `Key` value shares
/// its instance across scopes (and even lets another scope adopt it without
/// re-registering). Declare one key per service and one scope per process.
pub struct Key[T] {
  priv name : String
  priv mut instance : T?
}

///|
pub fn[T] Key::new(name : String) -> Key[T] {
  { name, instance: None, }
}

///|
/// The service's registered name, for logs and error messages.
pub fn[T] Key::name(self : Key[T]) -> String {
  self.name
}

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
  /// Shutdown hooks registered through [Scope::provide_with_shutdown].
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
/// Register a lazy provider for `key`. Nothing runs until the first
/// [Scope::get]. Registering the same key twice silently replaces the
/// provider as long as the service has not been built yet.
pub fn[T] Scope::provide(
  self : Scope,
  key : Key[T],
  make : (Scope) -> T raise,
) -> Unit {
  self.inits.set(key.name, scope => {
    let instance = make(scope)
    key.instance = Some(instance)
  })
}

///|
/// Register a lazy provider with a shutdown hook. The hook runs only if the
/// service was built, in reverse completion order relative to other built
/// services.
pub fn[T] Scope::provide_with_shutdown(
  self : Scope,
  key : Key[T],
  make : (Scope) -> T raise,
  shutdown : (T) -> Unit raise,
) -> Unit {
  self.provide(key, make)
  self.hooks.set(key.name, () => {
    match key.instance {
      Some(instance) => shutdown(instance)
      None => ()
    }
  })
}

///|
/// Resolve `key`, running its provider on first use. Inside a provider,
/// dependencies are resolved through the same scope:
/// `Repo::{ db: scope.get(db_key) }`.
///
/// Raises `NotProvided` when nothing is registered under the key, `Cyclic`
/// when resolution re-enters a service that is still building, and otherwise
/// propagates whatever the provider raised. A failed provider leaves no
/// state behind, so the next [Scope::get] retries it.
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
    // instance. Reaching this abort means a bug in di itself.
    None =>
      abort("di: internal error: provider for '\{key.name}' built nothing")
  }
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

[English](README.md) | [简体中文](README.zh-CN.md)

# do

MoonBit 的惰性依赖注入容器，设计上对标 Go 的 [samber/do](https://github.com/samber/do)：服务按需构建、只构建一次、依赖在构建时注入、关闭时按逆序执行钩子。

纯 `moonbitlang/core` 实现，零反射、零 FFI，各后端（native / wasm / js）通用。

## 为什么需要 Key

samber/do 用**类型**定位服务：`do.Provide(injector, NewUserStore)` 和 `do.Invoke[*Greeter](injector)` 背后靠 `reflect` 把构造函数的返回类型变成运行时服务名。MoonBit 的泛型在运行时擦除——没有 `reflect.TypeOf` 可以当索引。显式的类型化 `Key[T]` 就是反射的替代品：每个服务一个常量，只声明一次。

其余全部一一对应：

| samber/do | AgenticTimes/do |
|---|---|
| `injector := do.New()` | `let scope = @do.Scope::new()` |
| `do.Provide(injector, NewUserStore)` | `scope.provide(store_key, ...)` |
| provider 里的 `do.MustInvoke[UserStore](i)` | provider 里的 `scope.get(store_key)` |
| `do.Invoke[*Greeter](injector)` | `scope.get(greeter_key)` |
| `do.Shutdown(injector)` | `scope.shutdown()` |
| `Service.Shutdowner` 接口 | `provide_with_shutdown(key, make, hook)` |



```bash
moon add AgenticTimes/do
```

在 `moon.pkg` 中引入（默认别名即 `@do`）：

```json
import {
  "AgenticTimes/do",
}
```

## 用法

samber/do README 的示例（用户存储 + 问候器），逐行平移：

```moonbit
// --- 服务定义 ---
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

// --- key：每个服务一个，只声明一次（这就是被反射藏掉的部分） ---
let store_key : @do.Key[MemoryUserStore] = @do.Key::new("user_store")
let greeter_key : @do.Key[Greeter] = @do.Key::new("greeter")

// --- 装配 ---
let scope = @do.Scope::new()
scope.provide(store_key, _ => MemoryUserStore::{})
// 下面这行就是我们的 do.MustInvoke[UserStore](i)
scope.provide(greeter_key, scope => Greeter::{ store: scope.get(store_key) })

// --- 解析（我们的 do.Invoke[*Greeter](injector)） ---
let greeter = scope.get(greeter_key)
println(greeter.greet(1)) // Hello, Alice
```

优雅关闭——已构建服务按逆序执行钩子，失败被收集而不中断：

```moonbit
let failures : Array[(String, @do.ServiceError)] = scope.shutdown()
```


错误处理：`Scope::get` 可能抛出 `@do.ServiceError`（`NotProvided` / `Cyclic`），或透传 provider 自身抛出的任意错误。消费方用 `is` 模式解构：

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

## 语义说明

- **惰性 + 单次**：provider 在首次 `get` 时执行，实例记忆化在 `Key[T]` 内部；provider 抛错不留状态，下次 `get` 可重试。
- **循环依赖**：构建中再次解析同一 key 会抛 `Cyclic`，不会死循环。
- **Key 即身份**：实例记忆化在 `Key` 值里，共享 `Key` 即共享实例（跨 scope 亦然）。约定：每个服务一个 key，每个进程一个 scope。
- **关闭顺序**：按"创建完成"的逆序执行，未构建过的服务跳过；钩子失败不中断其余清理，失败以 `(服务名, ServiceError)` 数组返回。
- **线程模型**：容器非线程安全。适用于单事件循环的 async 服务（如 `moonbitlang/core/async` 的 HTTP server）；不要在 provider 内 await——依赖图应在启动时同步构建。

## 开发

```bash
moon test                # 7 个用例：记忆化、依赖注入、循环检测、重试、关闭顺序与失败收集
moon publish --dry-run   # 发布前校验
```

MIT License.

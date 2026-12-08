[English](README.md) | [简体中文](README.zh-CN.md)

# do

MoonBit 的惰性依赖注入容器，设计上对标 Go 的 [samber/do](https://github.com/samber/do)：服务按需构建、只构建一次、依赖在构建时注入、关闭时按逆序执行钩子。

纯 `moonbitlang/core` 实现，零反射、零 FFI，各后端（native / wasm / js）通用。

## Key 去哪了

samber/do 用**类型**定位服务：`reflect` 把构造函数的返回类型变成运行时服务名。MoonBit 的泛型在运行时擦除——没有 `reflect.TypeOf`，也没有宏——所以**必然**需要某个运行时值来承载类型，这是语言边界，绕不开。

`do` 的做法是让这个值**隐身**：

- `provide` **返回**类型化 key，`T` 从你的 provider 自动推断——你永远不用写 `Key[T]`，也不用构造它。
- 入口服务连 key 变量都不需要——`build` 直接返回服务本身。

| samber/do | AgenticTimes/do |
|---|---|
| `injector := do.New()` | `let scope = @do.Scope::new()` |
| `do.Provide(injector, NewUserStore)` | `let store = scope.provide(_ => ...)` |
| provider 里的 `do.MustInvoke[UserStore](i)` | provider 里的 `scope.get(store)` |
| `do.Invoke[*Greeter](injector)` | `scope.build("greeter", ...)` |
| `do.Shutdown(injector)` | `scope.shutdown()` |

## 安装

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

// --- 装配：provide 返回句柄，T 从 provider 自动推断 ---
// 名字是可选的诊断信息；不写就自动叫 svc#N
let scope = @do.Scope::new()
let store = scope.provide(_ => MemoryUserStore::{})

// provider 内的 scope.get(store) 就是我们的 do.MustInvoke[UserStore](i)
// build = 注册 + 立即解析：入口服务全程不碰 key
let greeter = scope.build(scope => Greeter::{ store: scope.get(store) })
println(greeter.greet(1)) // Hello, Alice

// --- 优雅关闭：钩子经 shutdown= 注册，逆序执行 ---
let failures : Array[(String, @do.ServiceError)] = scope.shutdown()
```

带清理钩子的 provider：

```moonbit
let db_key = scope.provide(_ => Db::open("sqlite::memory:"), name="db", shutdown=db => {
  db.close()
})
```

错误处理：`Scope::get` / `Scope::build` 可能抛出 `@do.ServiceError`（`NotProvided` / `Cyclic`），或透传 provider 自身抛出的任意错误。消费方用 `is` 模式解构：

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

- **惰性 + 单次**：provider 在首次 `get`/`build` 时执行，实例记忆化在 key 内部；provider 抛错不留状态，下次解析可重试。
- **循环依赖**：构建中再次解析同一 key 会抛 `Cyclic`，不会死循环。
- **Key 即身份**：实例记忆化在 `Key` 值里，共享 key 即共享实例（跨 scope 亦然）。key 只应在一个 scope 的装配图内流转。
- **名字是可选诊断**：需要 `Cyclic("db")` 这样可读的错误时传 `name="db"`，否则自动编号 `svc#N`。
- **关闭顺序**：按"创建完成"的逆序执行，未构建过的服务跳过；钩子失败不中断其余清理，失败以 `(服务名, ServiceError)` 数组返回。
- **线程模型**：容器非线程安全。适用于单事件循环的 async 服务（如 `moonbitlang/core/async` 的 HTTP server）；不要在 provider 内 await——依赖图应在启动时同步构建。

## 开发

```bash
moon test                # 9 个用例：记忆化、依赖注入、build、循环检测、重试、key 身份、关闭顺序与失败收集
moon publish --dry-run   # 发布前校验
```

MIT License.

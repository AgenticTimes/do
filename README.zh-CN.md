[English](README.md) | [简体中文](README.zh-CN.md)

# do

MoonBit 的惰性依赖注入容器，设计上对标 Go 的 [samber/do](https://github.com/samber/do)：服务按需构建、只构建一次、依赖在构建时注入、关闭时按逆序执行钩子。

纯 `moonbitlang/core` 实现，零反射、零 FFI，各后端（native / wasm / js）通用。

## Key 去哪了——逃不掉的三选二

samber/do 用**类型**定位服务：`reflect` 把构造函数的返回类型变成运行时服务名。MoonBit 泛型运行时擦除——没有 `reflect.TypeOf`、没有宏——所以**必然**存在一个承载类型的运行时值。它总得住在某个地方，于是三选一：

| 装配风格 | 全局？ | 穿签名传参？ | 任意上下文惰性解析？ |
|---|---|---|---|
| key 作顶层常量（`Key::new` + `register`） | 是 | 否 | 是 |
| key 由 `provide` 返回、随签名传递 | 否 | 是 | 是 |
| **key 是 `boot()` 里的局部变量——容器不出 boot** | 否 | 否 | 否（消费者拿纯值） |

Go 靠反射三者兼得；MoonBit 只能选两个。多数应用的甜点是第三行——这也正是 samber/do 应用的实际形态：`main` 里装配，值往外流。

## 安装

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

samber/do README 的示例（用户存储 + 问候器），逐行平移——
装配是一个 `boot` 函数，key 是**局部变量**；消费者拿纯值，容器不出 boot：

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

struct App {
  greeter : Greeter
}

// --- 装配：key 是局部变量，无全局、无传参 ---
fn boot() -> (App, @do.Scope) {
  let scope = @do.Scope::new()
  let store = scope.provide(_ => MemoryUserStore::{})
  // provider 内的 scope.get(store) 就是我们的 do.MustInvoke[UserStore](i)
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

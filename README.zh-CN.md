[English](README.md) | [简体中文](README.zh-CN.md)

# do

MoonBit 的惰性依赖注入容器，设计上对标 Go 的 [samber/do](https://github.com/samber/do)：服务按需构建、只构建一次、依赖在构建时注入、关闭时按逆序执行钩子。

纯 `moonbitlang/core` 实现，零反射、零 FFI，各后端（native / wasm / js）通用。

## 与 samber/do 的差异

samber/do 通过反射用类型参数 `Invoke[T]()` 定位服务；MoonBit 没有运行时反射，因此改用**显式的类型化 `Key[T]`** 作为服务句柄——每个服务声明一个常量 key，其余体验一致。

| samber/do | AgenticTimes/do |
|---|---|
| `do.Provide(inj, name, fn)` | `scope.provide(key, make)` |
| `do.Invoke[T](inj)` | `scope.get(key)` |
| `do.Shutdown(inj)` | `scope.shutdown()` |
| `Service.Shutdowner` 接口 | `provide_with_shutdown(key, make, hook)` |
| 按类型（反射）定位 | 按显式 `Key[T]` 定位 |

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

```moonbit
// 1. 每个服务声明一个类型化 key（顶层常量）。
let db_key : @do.Key[Db] = @do.Key::new("db")
let repo_key : @do.Key[Repo] = @do.Key::new("repo")

// 2. 注册惰性 provider，依赖在 provider 内通过同一个 scope 解析。
let scope = @do.Scope::new()
scope.provide(db_key, _ => Db::open("sqlite::memory:"))
scope.provide_with_shutdown(repo_key, scope => Repo::new(scope.get(db_key)), repo =>
  repo.close())

// 3. 首次 get 时构建并记忆化；后续 get 返回同一实例。
let repo = scope.get(repo_key)

// 4. 优雅关闭：已构建服务按逆序执行钩子，失败的钩子被收集而不中断。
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
- **关闭顺序**：按"创建完成"的逆序执行，未构建过的服务跳过；钩子失败不中断其余清理，失败以 `(服务名, ServiceError)` 数组返回。
- **线程模型**：容器非线程安全。适用于单事件循环的 async 服务（如 `moonbitlang/core/async` 的 HTTP server）；不要在 provider 内 await——依赖图应在启动时同步构建。

## 开发

```bash
moon test                # 7 个用例：记忆化、依赖注入、循环检测、重试、关闭顺序与失败收集
moon publish --dry-run   # 发布前校验
```

MIT License.

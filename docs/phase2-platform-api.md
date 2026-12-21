# 阶段二：DeepSeek 平台私有接口笔记

> 这些是 **platform.deepseek.com 网页端的私有接口**，不是官方公开 API。
> 无契约、可能随时变更。凭据是**账号级会话 token（userToken）**，权限远大于 API Key。

## 已用有效 token 实测确认（2026-10-09）

### 响应包络是两层，且有两级错误码

```json
{ "code": 0, "msg": "",
  "data": { "biz_code": 0, "biz_msg": "",
            "biz_data": { … } } }
```

- 顶层 `code`/`msg`：传输与鉴权层。鉴权失败是 **HTTP 200 + `code:40003`**（不是 401）；
  缺 token 是 `code:40002`。
- `data.biz_code`/`biz_msg`：**业务层**。实测参数错误时顶层 `code` 仍是 0，
  而 `biz_code:1, biz_msg:"INVALID_PARAM"`。**只查顶层会把业务错误当成"没有数据"静默吞掉。**

### 各端点的 `biz_data` 形态（实测）

| 端点 | `biz_data` | 说明 |
|---|---|---|
| `usage/amount?month=&year=` | **对象** `{total, days}` | `amount` 值是**字符串** |
| `usage/cost?month=&year=` | **数组** `[{total, days, currency}]` | 币种在这里 |
| `usage/export?month=&year=` | **ZIP** | 内有 `amount-*.csv` 与 `cost-*.csv` |
| `usage/by_api_key/*` | **`null`** | 见下 |

### `by_api_key/*` 走不通

- 传 `month`/`year` → `{"detail":[{"loc":"query.end"}]}`（校验层要求 `end`）
- 传 `start`/`end`/`tz` → `biz_code:1 INVALID_PARAM`
- **两种都不行，`biz_data` 始终为 `null`。已弃用。**

逐 Key 数据只能靠 `usage/export`。

### `usage/export` 的参数是 `month`/`year`，**不是 `start`/`end`**

传 `start`/`end` 会得到 `biz_code:1 INVALID_PARAM`（而且是 JSON，不是 ZIP）。
用 `month`/`year` 才返回 ZIP（`PK\x03\x04` 开头）。

### 导出 CSV 的真实结构

`amount-YYYY-MM.csv`：

```
user_id,utc_date,model,api_key_name,api_key,type,price,amount
…,2026-10-07,deepseek-chat,示例-Key,sk-xxxx***…***0000,input_cache_miss_tokens,0.000001,12000
```

- **`type` 用**小写下划线**：`input_cache_hit_tokens` / `input_cache_miss_tokens` /
  `output_tokens` / `request_count`**，与月度接口的 `PROMPT_CACHE_HIT_TOKEN` 等**命名完全不同**。
  只认一种会让 CSV 的每一行被静默跳过。
- `request_count` 行的 `price` 是**空字符串**。
- 行尾是 **CRLF**。
- `api_key` 列是打码的（例如 `sk-xxxx***…***0000`）。

`cost-YYYY-MM.csv` 是**另一种表头**：`user_id,utc_date,model,wallet_type,cost,currency`。

### 其他实测结论

- 月度接口会返回**全部模型**的零值行（实测 6 个里 5 个全为 0），界面需过滤，否则是一堆空条。
- `days` 各类型之和与 `total` **严格一致**（已逐一核对）。
- `PROMPT_TOKEN` 类型存在但**恒为 0**，属废弃字段；刻意不解析，以免它真有值时与「命中+未命中」重复计数。
- `x-client-platform: web` **不是必需的**。
- `amount`/`price`/`cost` 都是**字符串**，且小数位很长（如 `"3.2251340800000000"`）。

### 两个 Swift 层的陷阱（真实踩到）

1. **Swift 把 CRLF 视作单个 `Character`（字素簇）。**
   解析 CSV 时 `case "\n"` **匹配不上 `\r\n`**，整个文件会被当成一行，
   报出「缺少必需列」这种误导性错误。必须在 switch 里同时列出 `"\n"`、`"\r\n"`、`"\r"`。
2. **Foundation 没有原生 ZIP 解压**：`FileManager.unzipItem` 不存在，
   `AppleArchive` 处理的是 `.aar`。所以用系统 `/usr/bin/ditto -x -k`。

## 请求头（三个端点通用）

```
authorization: Bearer <userToken>
user-agent:    Mozilla/5.0 ... Chrome/120 ...    ← 需要伪装，否则可能被拒
referer:       https://platform.deepseek.com/usage
accept:        application/json
```

token 来源：登录 platform.deepseek.com 后，浏览器的 `localStorage.userToken`。

## 端点

两套实现走的路径不完全一样，实现时**优先试 A 组**（更直接），失败再退 B 组。

| 组 | 端点 | 参数 | 用途 |
|---|---|---|---|
| A | `GET /api/v0/usage/by_api_key/amount` | `start`, `end`（unix）, `tz` | 按 Key 的每日 token |
| A | `GET /api/v0/usage/by_api_key/cost` | `start`, `end`, `tz` | 按 Key 的每日消费 |
| B | `GET /api/v0/usage/amount` | `month`(1-12), `year` | 本月 token（分模型 + 分日） |
| B | `GET /api/v0/usage/cost` | `month`, `year` | 本月消费（分模型 + 分日） |
| B | `GET /api/v0/usage/export` | `start`, `end`（unix）, `tz=0` | 今日明细，**返回 ZIP** |
| — | `GET /api/v0/users/get_user_summary` | 无 | 会话态下的余额（替代 API Key 余额） |

`tz` 是**当前时区相对 UTC 的秒数偏移**（例如北京时间 `28800`）。注意 B 组的 export 实现里写的是 `tz=0`。

## 响应结构

### 1. `usage/amount`（本月 token）

```json
{ "data": { "biz_data": {
    "total": [ { "model": "deepseek-chat",
                 "usage": [ { "type": "PROMPT_CACHE_HIT_TOKEN", "amount": 1234 } ] } ],
    "days":  [ { "date": "2026-10-07",
                 "data": [ { "model": "deepseek-chat",
                             "usage": [ { "type": "RESPONSE_TOKEN", "amount": 567 } ] } ] } ]
} } }
```

**token 类型（`type` 字段的取值）**：

| type | 含义 |
|---|---|
| `REQUEST` | 请求次数（**不是 token，统计时要排除**） |
| `PROMPT_CACHE_HIT_TOKEN` | 输入 · 缓存命中 |
| `PROMPT_CACHE_MISS_TOKEN` | 输入 · 缓存未命中 |
| `RESPONSE_TOKEN` | 输出 |

### 2. `usage/cost`（本月消费）

```json
{ "data": { "biz_data": [
    { "currency": "CNY",
      "total": [ { "model": "...", "usage": [ { "type": "...", "amount": 1.23 } ] } ],
      "days":  [ { "date": "...", "data": [ { "model": "...", "usage": [ ... ] } ] } ] }
] } }
```

> ⚠️ **最容易踩的差异**：`cost` 的 `biz_data` 是**数组**（取 `[0]`），
> 而 `amount` 的 `biz_data` 是**对象**。两者不能共用同一套解析代码。

### 3. `usage/export`（今日明细，ZIP）

- 返回 **ZIP 二进制**（`accept: application/octet-stream`）
- ZIP 内含 CSV，**文件名包含 `amount`** 的那一份才是我们要的
- CSV 列：

| 列 | 说明 |
|---|---|
| `utc_date` | UTC 日期 |
| `model` | 模型名 |
| `api_key_name` | **API Key 名称 —— 只有这个接口有** |
| `type` | 同上的 token 类型 |
| `amount` | 数量 |
| `price` | 单价，`cost = price × amount` |

> **分 API Key 筛选只能靠这个接口**（或 A 组的 `by_api_key/*`）。
> B 组的月度接口完全不返回 `api_key_name`。

## 实现要点

1. **时区口径**：`days[].date` 与 CSV 的 `utc_date` 都是 **UTC 日**。
   所以「今日（北京时间）」必须走 `usage/export` 带 `tz` 偏移的窗口，不能用月度接口的当日桶。
2. **历史总消费**：逐月回溯调 `usage/cost`，**连续 3 个月为 0 就停止**，上限 48 个月。
   不要一次拉全部历史，接口很慢。
3. **缓存**：用量 60 秒，历史总额 10 分钟。请求超时分别设 15s / 8s。
4. **鉴权失败识别**：HTTP 401/403，**或者** HTTP 200 但包络里带鉴权错误码。
   后者容易漏掉——必须在解析前检查包络。
5. **响应体积**：给响应体和 ZIP 设上限（参考实现用 512KB / 64MB），避免异常响应打爆内存。
6. **金额是字符串**：`amount`/`price` 可能以字符串返回，解析要容错。

## 已实现的解析层与验证

`src/Platform/PlatformUsage.swift` 是**不发任何网络请求**的纯解析/聚合层，
由 `tools/verify-usage-parsing.sh` 用合成数据验证（29 项断言，覆盖上面每一个坑，
含「分 API Key」这个核心能力）。网络客户端、Keychain、界面尚未实现。

写这一层时**被测试抓到的两个错误**，记下来以免重犯：

1. **包络是两层**：`data` → `biz_data`。当成一层写会报
   `keyNotFound: "total" ... Path: data`。注意错误信息里的 path **只到 `data`**，
   很容易误以为是把 `biz_data` 的名字写错了，实际是少了一层。
2. **日级桶不能重映射**。`utc_date` 代表**整个 UTC 自然日**，它横跨两个本地自然日，
   无法无损换算成本地日。（我最初写了个「平移日期标签」的重映射函数，是错的，已删。）
   要「本地今日」必须把本地自然日换算成 **UTC 时间窗口**去请求 `usage/export`，
   服务端按窗口返回，而不是事后平移桶的标签。

## 风险（实现前需知悉）

1. **无契约**：DeepSeek 改版即失效，且不会有任何预告。
2. **凭据等级提升**：`userToken` 是完整账号会话，泄漏后果远重于泄漏一个 API Key。
   本项目的决定是**存 Keychain**，不落明文文件。
3. **ToS 灰色地带**：属于自动化访问网页私有接口，需自行判断。
4. **`usage/export` 最重**：要处理 ZIP 解包 + CSV 解析，是三个端点里实现成本最高的。

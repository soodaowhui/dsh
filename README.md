# dsh-plugin-quota

**DeepSeek Harness Web 的订阅用量 / 余额悬浮窗** —— 在输入框正上方同时显示 Kimi For Coding、OpenCode、OpenCode Go 的套餐用量与 DeepSeek 余额。

UI 与交互照搬 [`dsh-plugin-balance`](https://github.com/Andrew111888/dsh-plugin-balance)：同一张悬浮卡片、可拖动、可折叠成小胶囊、悬停展开、亮暗主题自适应。

## macOS 菜单栏版

同一个数据来源、同一套凭据顺序，另有一个独立的 Swift / SwiftUI 菜单栏 App，见 [`macos/`](macos/)：默认在菜单栏显示一枚小胶囊（`● Kimi 3% · OC Go 7% · DeepSeek ¥60.37`），点一下弹出完整面板。它不依赖 DSH 运行。

```bash
cd macos && scripts/build.sh --run
```

## 显示什么

| 账户 | 数据来源 | 展示 |
| --- | --- | --- |
| **Kimi For Coding** | `GET https://api.kimi.com/coding/v1/usages`（`KIMI_API_KEY`） | 5 小时窗口 + 每月额度（`limit_month_total` 与 `limit_month_code` 取较高者） |
| **OpenCode Go** | `GET https://opencode.ai/zen/go/v1/usage`（`OPENCODE_API_KEY`） | 5h / 每周 / 每月三个窗口的已用百分比 |
| **OpenCode** | `GET https://opencode.ai/console/api/policies/current-budgets`（`OPENCODE_API_KEY`，可选 `x-org-id`） | Console 预算：已用金额 / 上限（OpenCode Zen 没有订阅窗口接口） |
| **DeepSeek** | `GET https://api.deepseek.com/user/balance`（`DEEPSEEK_API_KEY`） | 账户余额（含赠送 / 充值拆分） |
| **其他服务商** | 自定义 baseUrl + path + 返回类型 | 预留接口，见下文 |

百分比一律表示「已用」：<80% 绿、80–95% 黄、≥95% 红。

## 安装

插件带 `dsh.bundle` manifest，可直接作为 bundle 安装（本地目录也可以）：

```bash
dsh plugin add /绝对路径/dsh-plugin-quota
# 或
dsh plugin --profile desktop add /绝对路径/dsh-plugin-quota
```

也可以由 Plugin Manager 的 **Add plugin** 选择该目录。装好后刷新页面，输入框上方会出现胶囊。

## 凭据从哪来

按顺序尝试，前一个成功就不再往下走：

1. 插件设置里手填的 Key（存在浏览器 `localStorage`，请求时通过请求头传给宿主）。
2. DSH 凭据 / 环境变量：`KIMI_API_KEY`、`OPENCODE_API_KEY`（或 `OPENCODE_GO_API_KEY` / `OPENCODE_ZEN_API_KEY`）、`DEEPSEEK_API_KEY`。
3. 本机 CLI 已登录的凭据（方便直接用 CLI 的人）：
   - **OpenCode / OpenCode Go**：读 `~/.local/share/opencode/auth.json` 里对应条目的 `key`。
   - **Kimi For Coding**：读最新的 `~/.kimi-code/credentials/kimi-code.json`（其次 `~/.kimi/credentials/kimi-code.json`）；access token 未过期就直接用，过期则用其中的 refresh token 走 `POST https://auth.kimi.com/api/oauth/token` 续期，并把新 token **写回同一个文件**——只在文件里的 refresh token 仍是本次使用的那一个时才写（避免覆盖 CLI 刚换过的新 token）。

也就是说：已经用 `kimi` / `opencode` 登录过的话，装完刷新页面就能看到数据，不用再填 Key。

## 使用

- **只有两种形态**：小胶囊 ↔ 卡片。胶囊上每个账户只显示主窗口百分比 / 余额；**悬停 0.2 秒**或**单击**就直接展开成卡片并打开明细，移开鼠标（约 1 秒宽限后）自动收回。可拖动，位置会记住。
- **卡片**：每个启用的账户一行，右侧是百分比徽章或余额。
- **ⓘ 明细**：每个窗口一条进度条、重置时间；OpenCode 预算还会显示「已用 $x / 上限 $y」。
- **开关按钮**：勾选要显示的账户；为选中账户填写浏览器本地 API Key（留空则使用 DSH 凭据），OpenCode 可填组织 ID，自定义接口可填基地址 / 路径 / 返回类型。

已配置 DSH 凭据的账户会在首次打开时自动显示，无需手动勾选。

## 其他服务商（预留接口）

在设置里选「自定义额度接口」：

- 厂商下拉来自 DSH 模型列表，会自动带出 `baseURL` 与 `apiKeyEnv`；也可以手填。
- 密钥默认由宿主按该厂商的 `apiKeyEnv` 解析，不会发到浏览器；手填 Key 会覆盖它。
- 路径留空时宿主会依次尝试常见余额 / 额度路径。
- 想新增内置厂商？在 `lib/index.js` 的 `PROVIDERS` 里加一条并写一个 `parse` 函数即可，客户端只认 `usage` / `balance` 两种结果。

## 安全与限制

- 所有查询都经 DSH 宿主同源代理（`/api/dsh-plugin-quota/query`）发出；密钥留在 DSH 凭据库，只有浏览器手填的 Key 才会以请求头形式下发一次。
- 结果缓存 30 秒，`fresh=1` 可强制刷新；客户端每 30 分钟自动刷新一次。
- 需要代理时：配置 `llm-pi-ai` 的 `proxy` 设置，或设置 `HTTPS_PROXY`。宿主会在能解析到 `undici` 时走 `ProxyAgent`（本包不强制依赖 `undici`），否则退回直连。
- Kimi For Coding 的 `usages` 接口未在官方文档中公开，属社区验证接口；返回结构变化时卡片会显示「接口未返回用量窗口」而不是乱码。
- 复用 CLI 凭据只读取上面两个文件；只有 Kimi 的 token 续期会写文件（带「同一 refresh token」校验），不会改动其它内容。
- OpenCode Zen 的余额只能通过网页控制台查看，API Key 无法读取，因此这里显示的是 Console 预算。

## 目录

```
lib/index.js       宿主半：provider 表、解析器、同源代理路由
lib/client.js      浏览器半：悬浮窗（模块加载器 bundle）
locale/{zh,en}.json  插件标题 / 描述 / 详情文档
icon.svg           插件图标
docs/              详情页预览图
```

## 推送前检查（公开仓库必做）

本仓库托管在 GitHub（公开，`git@github.com:soodaowhui/dsh.git`），所以每次推送前都要过一遍敏感信息检查：

```bash
scripts/check-secrets.sh            # 检查所有被跟踪的文件
scripts/check-secrets.sh --staged   # 额外检查已暂存内容（pre-push 钩子用的就是这个）
scripts/check-secrets.sh --self-test # 用假密钥验证检查器本身还有效
```

- 覆盖：明文密钥（`sk-` / `ghp_` / `AKIA` / JWT / 私钥）、写死的凭据赋值、用户名 / 公司邮箱 / 内网域名与内网 IP、不该入库的 `.env` 与私钥文件；提交者身份只做警告。
- 命中即退出码 1 并列出 `文件:行号`；确认是误报就写进 [`scripts/secret-allowlist.txt`](scripts/secret-allowlist.txt)（只放公开标识符与接口域名，绝不放真实密钥）。
- 新克隆先跑一次 `scripts/install-hooks.sh`，之后每次 `git push` 都会自动执行同一套检查，失败会直接拦下推送（勾子放在 `.githooks/`，通过 `core.hooksPath` 生效）。

## 许可证

[BSD-3-Clause](LICENSE)，派生自 BSD-3-Clause 的 `dsh-plugin-balance`。

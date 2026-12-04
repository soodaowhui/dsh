# DSH Quota（macOS 菜单栏版）

菜单栏上一个**会变色的小圆环**（只占 18pt），把指针移上去展开成**胶囊**显示各个账户的用量 / 余额，**点一下**弹出**完整面板**（每个窗口的进度条、重置时间、刷新与设置）。三个状态，默认不再占满菜单栏。

数据来源、凭据顺序与 DSH 插件 [`dsh-plugin-quota`](..) 完全一致，但这是一个独立的 Swift / SwiftUI 菜单栏 App，不依赖 DSH 运行。它放在仓库的 `macos/` 目录下，插件本身（`lib/`、`locale/`、`cordis.patch.yml` 等）仍在仓库根目录。

```
默认     ◔                                                  ← 18pt 圆环，颜色 = 最紧的那个账户
悬停     ● Kimi 0% 45%  ·  Go 0% 3% 25%  ·  DS ¥88.03  ·  Cursor 0%
                        ↓ 单击
面板：    账户额度                    ⟳  ⚙
          ● Kimi For Coding            5h 3%  每周 5%
            5h   11/17 20:09 重置       3%
            每周 11/24 09:09 重置       5%
          ● OpenCode Go                5h 7%  每周 2%  每月 1%
            ...
          ● DeepSeek 余额                      ¥61.89
```

## 账户与接口

| 账户 | 接口 | 面板显示 |
| --- | --- | --- |
| Kimi For Coding | `api.kimi.com/coding/v1/usages` | 5 小时 / 每周 / 每月额度（月度取 `limit_month_total` 与 `limit_month_code` 较高者） |
| OpenCode Go | `opencode.ai/zen/go/v1/usage` | 5h / 每周 / 每月已用百分比 |
| OpenCode | `opencode.ai/console/api/policies/current-budgets` | Console 预算：已用金额 / 上限（Zen 没有订阅窗口接口） |
| DeepSeek | `api.deepseek.com/user/balance` | 余额 |
| Cursor | `api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage`（ConnectRPC） | 总用量 + Auto / API 分桶；有上限时还显示已用金额 |

百分比一律表示「已用」：<80% 绿、80–95% 黄、≥95% 红。每 30 分钟自动刷新，也可点 ⟳ 或右键菜单「立即刷新」。

### 小圆环怎么变色

- 圆环的填充比例 = 所有已启用用量账户里**已用百分比最高**的那个（0% 时只剩底环）。
- 颜色跟着这个最高值走：**任意一个账户 ≥80%** 变黄、**任意一个 ≥95%** 变红，全部正常就是绿——只要有一个账户快用完，图标就会变色提醒。
- 查询失败 / 尚未刷新时是**灰色**（表示"不知道"，而不是"用完了"）。
- 悬停 0.12 秒展开胶囊，移开 0.3 秒收回；面板打开期间保持胶囊，关闭后重新按指针位置判断。

胶囊里每个账户会列出**它实际返回的所有时间窗口**：Kimi For Coding 是 5h + 每周（没有每月），OpenCode Go 是 5h + 每周 + 每月，OpenCode 是预算条数，Cursor 是当期总用量（Auto / API 两个分桶留在面板里，避免胶囊里出现三个含义不同的百分比）；某个窗口没有限额就不显示，不做占位。为了紧凑，胶囊里只显示百分比、不写窗口单位（顺序与接口返回一致：5h → 每周 → 每月），账户名也用了缩写（`Kimi` / `OpenCode` / `Go` / `DS`）；窗口名称与重置时间在面板和胶囊的悬停提示里。

## 凭据从哪来

按顺序尝试，前一个成功就不再往下走：

1. App 设置里手填的 Key（保存在 `~/Library/Application Support/DSHQuota/config.json`，权限 `0600`）。
2. DSH 凭据库 `~/.dsh/.credentials.yaml` 的 `refs:` 段（`KIMI_API_KEY` / `OPENCODE_API_KEY` / `DEEPSEEK_API_KEY`）。
3. 环境变量（同名）。
4. 本机应用 / CLI 已有的登录状态：
   - **OpenCode / OpenCode Go**：`~/.local/share/opencode/auth.json`
   - **Kimi For Coding**：`~/.kimi-code/credentials/kimi-code.json`（其次 `~/.kimi/...`）；access token 过期时用 refresh token 走 `POST https://auth.kimi.com/api/oauth/token` 续期，并**只在文件里的 refresh token 未被 CLI 换过时**原子写回同一个文件，权限保持 `0600`。
   - **Cursor**：先读 `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` 里的 `cursorAuth/accessToken`（SQLite 只读，不改动 Cursor 的数据）；Cursor 3.27 起这个值是加密的 `cursor-safe-storage:v1:…`，这时改读钥匙串里的 `cursor-access-token`（`security find-generic-password -s cursor-access-token -w`，带 3 秒超时，不会卡住刷新）。也可用环境变量 `CURSOR_ACCESS_TOKEN` 或设置里手填。

已登录 `kimi` / `opencode` CLI 的话，装好即可显示，不用再填 Key。

## 构建与运行

只需要命令行工具（Xcode Command Line Tools）即可，无需 Xcode 工程：

```bash
scripts/build.sh          # 产出 build/DSHQuota.app
scripts/build.sh --run    # 构建并（重新）启动
open build/DSHQuota.app   # 手动启动
```

App 以 `LSUIElement` 方式运行：没有 Dock 图标、没有窗口，只在菜单栏出现胶囊。

**退出**：面板右下角「退出」，或右键胶囊 →「退出」，或 `pkill -x DSHQuota`。

## 自检（不开界面）

```bash
build/DSHQuota.app/Contents/MacOS/DSHQuota --selftest        # 打印每个账户的解析结果
build/DSHQuota.app/Contents/MacOS/DSHQuota --credentials     # 打印每个账户解析到的凭据来源（不含密钥）
build/DSHQuota.app/Contents/MacOS/DSHQuota --render ./render # 把面板/设置/胶囊渲染成 PNG
build/DSHQuota.app/Contents/MacOS/DSHQuota --probe ./render  # 检查哪些 SwiftUI 元素可离屏渲染
build/DSHQuota.app/Contents/MacOS/DSHQuota --hover-test      # 图标↔胶囊的状态机断言
```

`--render` 还会输出 `pill-on-light.png` / `pill-on-dark.png`（把胶囊画在模拟的浅色 / 深色菜单栏上）并打印一组对比度数字，用来确认文字真的看得清：

```
light menu bar:  name=10.24  success=5.77  warning=6.14  error=5.90  accent=5.76
dark  menu bar:  name=11.49  success=9.07  warning=9.47  error=6.27  accent=7.28
```

`--render` 是验证 UI 的主要手段：SwiftUI 的 `ImageRenderer` 能把面板画成 PNG，不需要截屏。注意 AppKit 控件（`Button`/`TextField`/`Picker`/`Toggle`/`ProgressView`）在离屏渲染时会画成占位符，所以面板里的按钮一律用「视图 + `onTapGesture`」实现；设置页的两个输入框仍是原生控件，离屏渲染里会显示为占位符，这是预期行为。

启动日志写在 `~/Library/Application Support/DSHQuota/last-launch.log`（菜单栏 App 没有控制台，这是排查问题的入口），超过 256 KB 会在下次启动时自动清空，不会无限增长。

## 目录

```
Sources/DSHQuota/
  Bootstrap.swift    入口：@main，--selftest/--render/--probe 分支
  AppDelegate.swift  菜单栏胶囊、NSPopover 面板、右键菜单
  Store.swift        刷新调度、可用账户探测、配置读写
  Models.swift       账户/窗口/余额模型与格式化
  Providers.swift    四个厂商的请求与解析（与插件宿主同规则）
  Credentials.swift  凭据链：本机设置 → DSH → 环境变量 → CLI 登录
  PillRenderer.swift 胶囊绘制（跟随深浅色）
  PanelView.swift    完整面板与设置页（SwiftUI）
  SelfTest.swift     自检与离屏渲染
scripts/build.sh     编译 + 组装 .app + ad-hoc 签名
```

## 已知限制

- 只构建本机架构（Apple Silicon 或 Intel），没有做 universal 二进制。
- 没有做开机自启（需要的话可加 `SMAppService`），也没有 App 图标（菜单栏 App 不显示 Dock 图标）。
- 采用 ad-hoc 签名，仅在本地运行；分发需要开发者证书与公证。
- 菜单栏是半透明的（macOS 会按壁纸给它上色），浅色模式下也可能显示成深色。胶囊取色因此不看系统外观，而是读状态栏按钮自己的 `effectiveAppearance`（实测为 `VibrantDark` → 深色配色），外观变化时通过 KVO 重绘；切换壁纸 / 深浅色后胶囊会自动跟着变。
- OpenCode Zen 的余额只能从网页控制台看，API Key 读不到，所以面板显示的是 Console 预算。
- Cursor 的百分比来自它自己的「当期包含用量」口径（`planUsage.totalPercentUsed`），免费账户没有金额上限，因此不显示金额；付费账户若返回 `limit` 会额外显示「已用 $x / $y」。百分比**直接读接口给的值**，不自己按 `limit` 相除——免费档的分母是 `displayThreshold` 而不是 `limit`，自己算会错。
- Cursor 3.27 起会把 state.vscdb 里的令牌加密成 `cursor-safe-storage:v1:…`；遇到这种值不会把它当 Bearer 发出去，而是转去读钥匙串的 `cursor-access-token`，两者都拿不到时才提示手填 token 或设置 `CURSOR_ACCESS_TOKEN`。所有请求都拒绝跟随 302 跳转，避免把读到的本地令牌转发到别的域名。
- Kimi For Coding 的 `usages` 接口未在官方文档公开，属社区验证接口；结构变化时面板会显示「接口未返回可用的数据」而不是乱码。

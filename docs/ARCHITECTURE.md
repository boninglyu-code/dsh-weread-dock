# 架构与实现说明

## 为什么是这个形状

微信读书没有开放 API，也明确禁止第三方插件访问自己的站点（用 iframe 嵌入会直接弹封号警告）。所以在「合规」与「好用」之间取了这条路：

- **不做**中间人代理、不读 cookie 文件、不做账号托管
- **做**：用你自己的 Edge（`--app` 模式）打开你自己的账号，然后用 Win32 `SetWindowPos` 把那个窗口钉在屏幕右边

对微信读书来说这是一次普通浏览；对你来说它是一条侧栏。

## 组件

```
┌──────────────────────────────────────────────────────────────┐
│ DSH (Electron)                                               │
│  plugin/client.js ── fetch(no-cors) ──┐                      │
│     胶囊 + 面板（统计/荐书/外观）      │                      │
└───────────────────────────────────────┼──────────────────────┘
                                        ▼
                    127.0.0.1:19222  (TcpListener, 手写 HTTP)
                                        │
                    ┌───────────────────┴───────────────────┐
                    ▼                                       ▼
        weread-dock.ps1 -Hotkey                weread-stats.ps1
        GetAsyncKeyState 轮询                  raw.json → stats.json
        Ctrl+Alt+W / Ctrl+Alt+B
                    │
                    ▼
        msedge.exe --app=https://weread.qq.com/web/shelf
        --user-data-dir=<profile> --remote-debugging-port=9222
                    │
                    ▼ (CDP, 同源 fetch 带登录态)
        workbook 划线 / shelf 书架  →  weread-sync.ps1  →  library\
```

### 1. 侧栏窗口（`weread-dock.ps1`）

| 行为 | 实现 |
|---|---|
| 找窗口 | `Get-CimInstance Win32_Process` 按 `CommandLine -like "*$profileDir*"` 取 msedge PID，再 `EnumWindows` + `GetWindowThreadProcessId` 精确匹配 |
| 贴边 | `SystemParametersInfo(SPI_GETWORKAREA)` 取工作区，`SetWindowPos(HWND_TOPMOST)` |
| 收起/唤出 | `ShowWindow` + 记录 `dock-state.json` 里的可见性 |
| 热键 | 80ms 轮询 `GetAsyncKeyState(0x11/0x12/0x57|0x42)`，不用 `RegisterHotKey`（省掉消息循环） |
| 回书架 | CDP `Page.navigate` 到 `/web/shelf`（窄窗会隐藏顶部「我的书架」链接，所以给个热键） |

### 2. 本地控制端口

`-Server` 启动 100 行的 `TcpListener` HTTP responder，只监听 `127.0.0.1`，响应带 `Access-Control-Allow-Origin: *`，这样页面里 `fetch(url, {mode:'no-cors'})` 不会弹权限框。

> 早期试过注册 `weread-dock://` 自定义协议，但会弹系统「是否允许打开」对话框，弃用。

| 路由 | 说明 |
|---|---|
| `/toggle` `/shelf` `/status` | 窗口控制 |
| `/stats` `/insights` | 读 `library\stats.json` / `insights.json` |
| `/refreshstats` | 拉起 `weread-stats.ps1` 后重新读取 |

### 3. 数据同步（`weread-sync.ps1`）

PowerShell `ClientWebSocket` 直连 CDP（不需要 node / python）：

1. `http://127.0.0.1:9222/json/list` 找 `weread.qq.com` 的 target
2. `Runtime.evaluate` 执行 `fetch('/web/shelf/sync?synckey=0&teenmode=0&album=1')`
3. 遍历 `books[]`，每本 `fetch('/web/book/bookmarklist?bookId=<id>&synckey=0')`，取 `updated[]`
4. 落盘 `library\raw.json`，再渲染 `shelf.md` / `stats.md` / `notes\<书名>.md`

关键接口（2026-12 实测）：

| 接口 | 说明 |
|---|---|
| `GET /web/shelf/sync?synckey=0&teenmode=0&album=1` | `books[]`、`bookProgress[]`（含 `readingTime`） |
| `GET /web/book/bookmarklist?bookId=X&synckey=0` | 划线与想法在 **`updated[]`**（`markText`/`chapterName`/`type`/`range`） |
| `GET /web/book/readinfo?bookId=X` | 书籍信息 |
| `GET /web/book/getProgress?bookId=X` | 进度 |

已废弃（返回 404）：`/web/bookmarklist`、`/web/user/notebooks`、`/web/book/chapterInfos`、`/web/book/getBookInfo`。

### 4. DSH 插件（`plugin/`）

- `package.json` 声明 `dsh.bundle.patch` 与 `dsh.client`（平台 web、`immediately: true`）
- `cordis.patch.yml` 用 `- insert: [{ id, name }]` 把自己挂进 profile
- `client.js` 是裸 IIFE：等 `document.body` 出现后 append 胶囊，`MutationObserver` 兜底重挂
- 面板用 `fetch` 打本地端口；离线时优雅降级（面板提示「控制端口未运行」）

## 踩过的坑

| 坑 | 现象 | 解决 |
|---|---|---|
| PowerShell 5.1 按 GBK 读无 BOM 的 .ps1 | 中文乱码、引号错配、`The string is missing the terminator` | 所有脚本以 UTF-8 **with BOM** 保存 |
| 函数内 `$MyInvocation.MyCommand.Path` 为空 | 子进程 `-File ""` 秒退，pid 文件不生成 | 用 `$PSCommandPath` |
| 用 CommandLine 过滤杀进程 | 把执行命令的自己杀掉（exit 4294967295） | 过滤时排除 `$PID` |
| 读 Edge cookie 库 | `default/Network/Cookies` 被独占锁（Copy-Item / FileShare.ReadWrite / esentutl 全失败） | 不读 cookie，走 CDP |
| iframe 嵌入 weread.qq.com | 页面弹「请勿使用第三方插件…可能封号」 | 不做 iframe，改用真窗口贴边 |
| `Add-Type -AssemblyName System.Net.WebSockets` | PS5.1 报「缺少一个或多个所需程序集」 | 直接删掉这行，`ClientWebSocket` 本来就能用 |

## 数据文件

```
library/
  raw.json          原始快照 {syncedAt, progress[], books[], marks{bookId: []}}
  shelf.md          书架（按最近阅读）
  stats.md          阅读时长排行
  stats.json        给面板用的聚合（totals / top / recent / categories）
  insights.json     面板「荐书」页内容（可手写 / 可换成本地模型生成）
  notes/<书名>.md   每本有划线的书，按章节分组
```

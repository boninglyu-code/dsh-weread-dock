# 微信读书侧栏 · dsh-weread-dock

把微信读书塞进 DeepSeek Harness 的右边框：**右边一条蓝色胶囊，点一下就在 DSH 旁边贴边展开一个真实的微信读书窗口**，再点收起。右键胶囊（或 Alt + 点击）打开统计卡：阅读时长、读完本数、最近在读、分类分布，以及你自己的划线摘录。

不是 iframe，也不代理任何接口。胶囊只是「遥控器」，阅读发生在你自己登录的 Edge 窗口里。

![侧栏示意](docs/preview.png)

## 60 秒上手

三种装法，按你手上有什么选一种：

**A. 已经是 DSH 用户（推荐）**

1. 插件 → 安装 → 选 `D:\02.兴趣爱好\09.微信读书侧栏` 这个目录（或命令行 `dsh plugin --profile desktop add "D:\02.兴趣爱好\09.微信读书侧栏"`）；
2. 重启 DSH；
3. 右侧出现蓝色胶囊 → 点一下，右边就贴出微信读书窗口。

**B. 不装插件，只想单独用这个侧栏**

```powershell
cd "D:\02.兴趣爱好\09.微信读书侧栏"
powershell -NoProfile -ExecutionPolicy Bypass -File .\install.ps1
```

跑完桌面上会出现「微信读书侧栏」：双击 = 打开 / 收起，`-Uninstall` = 全部撤掉。
`-ExecutionPolicy Bypass` 不是可选项：Windows 默认禁止运行未签名脚本，少了它就报 `running scripts is disabled on this system`。

**C. 先看看效果、什么都不装**

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File ".\runtime\weread-dock.ps1" -Dock
```

只是把窗口贴到右边，不装插件、不加自启。

第一次点击会等几秒：插件在后台启动本地服务并打开 Edge。如果提示「没找到 Microsoft Edge」，装一下 Edge 再点。

### 怎么关掉

| 想关掉的东西 | 做法 |
|---|---|
| 阅读窗口（暂时） | 再点一次胶囊，或 `Ctrl + Alt + W` |
| 阅读窗口 + 后台服务 | 右键胶囊 → 外观 → 「完全退出」 |
| 插件本身 | DSH 里停用 / 移除插件；后台服务会一起收掉 |
| 开机自启 + 桌面图标 | `.\install.ps1 -Uninstall` |
| 数据 | 删掉 `%LOCALAPPDATA%\dsh-weread` |

阅读窗口自己和普通 Edge 窗口一样有最小化 / 关闭按钮，直接点 ✕ 也行。

## 它解决什么

- 写东西 / 看代码的时候想翻两页书，不用切窗口、不用 Alt+Tab；
- 读完的书越来越多，但「我到底读了多少、哪些书划了线」没有地方看；
- 微信读书网页版单独开一个窗口又总是被别的窗口盖住。

侧栏窗口用 Win32 `SetWindowPos` 钉在屏幕右侧工作区，并在最右边留出一条胶囊通道，随时点得到开关。第一次打开时 Edge 会抢一次焦点，之后收起/展开不再抢。DSH 窗口缩一点就能真正并排看。

## 要求

| 项目 | 要求 |
|---|---|
| 系统 | Windows 10 / 11（用了 Win32 API，macOS 和 Linux 不支持） |
| 浏览器 | Microsoft Edge（自动在 Program Files / LocalAppData / 注册表 `App Paths` 里找） |
| Harness | DeepSeek Harness ≥ 0.2.1 |
| 账号 | 你自己的微信读书账号，在侧栏窗口里登录一次即可 |

## 安装

三条路都指向上面的「60 秒上手」，这里只补两点：

- **插件市场**：还没上架（正在走 awesome-dsh-plugin 的审核），所以现在在插件市场里搜不到；等上架后是「插件 → 发现 → 搜微信读书」。
- **命令行**：`dsh` 不一定在 PATH 里。真实入口通常在 `C:\Users\<你>\AppData\Local\Programs\DeepSeek Harness\resources\runtime\cli\bin\dsh.cmd`，profile 名在本机是 `desktop`。

装好后重启 DSH（或重开页面）：右侧出现蓝色胶囊，说明 host 侧已经拉起本地服务。
## 用法

| 操作 | 效果 |
|---|---|
| 单击胶囊 | 展开 / 收起阅读窗口（第一次会自动打开 Edge 并落到书架） |
| 双击胶囊 | 直接回到书架 |
| 右键 / Alt + 单击 | 打开统计卡（统计 · 划线 · 荐书 · 外观，四页） |
| `Ctrl + Alt + W` | 全局唤出 / 收起（侧栏服务在跑的时候生效） |
| `Ctrl + Alt + B` | 全局回到书架 |
| 统计卡里的「同步我的书架」 | 抓一次书架与划线，生成统计（第一次约 1 分钟，之后只增量看变化） |

第一次点击会等几秒：插件在后台启动本地服务并打开 Edge。如果提示「没找到 Microsoft Edge」，装一下 Edge 再点。

## 数据与隐私

- 所有数据只写本机：`%LOCALAPPDATA%\dsh-weread`（可用环境变量 `WEREAD_DOCK_HOME` 改）。
  - `profile\`：独立的 Edge 用户目录，登录态在这
  - `library\`：`raw.json`（书架与划线原始数据）、`stats.json`、`insights.json`、每本书一个 Markdown 笔记
- 本地 HTTP 服务只监听 `127.0.0.1:19222`，不对外网开放；`/stats`、`/insights`、`/highlights` 返回你的阅读数据，所以**本机上的任何程序都能读到它**（没有鉴权，也不做 Origin 校验）。介意的话用完点「完全退出」，端口就没了。
- 同步走的是**你自己登录的页面**：在页面里调用微信读书自己的 Web 接口，插件不保存 cookie、不把数据发到任何第三方。
- 卸载插件不会删除 `%LOCALAPPDATA%\dsh-weread`，想清干净手动删这个目录即可。

## 本地服务接口

侧栏是一个独立的 PowerShell 常驻进程（不是 DSH 进程内），所以关掉 DSH 窗口它也还能用：

| 路由 | 说明 |
|---|---|
| `GET /health` | `{ ok, edge, home, version }` |
| `GET /status` | `{ ok, visible, syncing, error }` |
| `GET /toggle` | 展开 / 收起 |
| `GET /shelf` | 回到书架 |
| `GET /stats` | 统计 JSON |
| `GET /insights` | 摘录与荐书 JSON |
| `GET /sync` | 触发一次同步（后台跑，立刻返回） |
| `GET /syncstate` | 同步进度 `{ running, ok, message }` |
| `GET /refreshstats` | 只用已有 `raw.json` 重算统计 |

## 配置

插件设置里只有一项：`autoStart`（默认 `true`，DSH 启动时自动拉起服务；关掉后需要手动跑 `runtime\weread-dock.ps1 -Ensure`）。

侧栏宽度默认 440，可用 `-Width` 改：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\runtime\weread-dock.ps1 -Ensure -Width 520
```

## 排错

| 现象 | 处理 |
|---|---|
| 胶囊在但点击没反应 | `curl http://127.0.0.1:19222/health`，看服务是否活着；没有就重启 DSH |
| 提示没找到 Edge | 确认装了 Microsoft Edge；或手动指定 `-ProfileDir` 后运行 `runtime\weread-dock.ps1 -Dock` |
| 统计卡是空的 | 点「同步我的书架」；同步需要微信读书窗口处于打开状态并已登录 |
| 同步很慢 | 每本书一次请求 + 120ms 节流，三百多本的书架大约要 6 分钟；之后按 synckey 增量 |
| 窗口没有贴边 | 多显示器 / DPI 缩放场景下贴的是主屏工作区；拖动 DSH 窗口到目标屏幕后再点一次 |

## 开发

```
client.js              前端（浏览器里直接跑的极简 IIFE，无构建）
index.js               host 侧：启动 / 健康检查 / 日志
cordis.patch.yml       插件清单
runtime/weread-dock.ps1 侧栏窗口 + 本地 HTTP 服务 + 全局热键
runtime/weread-sync.ps1 通过 CDP 在页面里抓书架与划线
runtime/weread-stats.ps1 由 raw.json 生成 stats.json
```

PowerShell 脚本必须是 **UTF-8 with BOM**（Windows PowerShell 5.1 会把无 BOM 当 ANSI 读，中文注释直接报语法错误）。

## 说明

这是个人做的非官方插件，和微信读书 / 腾讯没有关系。它不修改客户端、不绕过会员限制、不提供下载，只是给网页版加了一个贴边窗口和一层统计。请遵守微信读书的用户协议。

## License

MIT

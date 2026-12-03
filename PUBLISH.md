# 怎么把它开源到 GitHub（没有账号也能 5 分钟搞定）

这个目录已经是**完整可开源的工程**（代码、文档、License、示例都在）。你只差一个 GitHub 账号。

## 方案 A：注册账号 + 脚本一键发布（推荐，约 5 分钟）

1. **注册**：<https://github.com/signup>（邮箱 + 密码 + 用户名，不用验证手机）
   - 用户名建议用英文小写，例如 `mingda-reads`，它会成为仓库地址的一部分
2. **生成 token**：登录后打开 <https://github.com/settings/tokens/new>
   - Note 随便填（如 `weread-publish`）
   - Expiration 选 30 days
   - 勾选 **`repo`** 这一整行
   - 拉到底点 `Generate token`，**复制以 `ghp_` 开头的那串**（只显示一次）
3. **发布**（在本目录里运行，替换用户名和 token）：

```powershell
cd "D:\02.兴趣爱好\09.微信读书侧栏"
powershell -NoProfile -ExecutionPolicy Bypass -File .\publish.ps1 -Owner 你的用户名 -Repo dsh-weread-dock -Token ghp_你的token
```

跑完会打印 `https://github.com/你的用户名/dsh-weread-dock`。把那个链接发给别人，对方就能 clone、提 issue、提 PR 了。

## 方案 B：装 GitHub Desktop，拖进去点「Publish」（适合不想碰命令行）

1. 装 <https://desktop.github.com/>，用新账号登录
2. `File → Add local repository` → 选 `D:\02.兴趣爱好\09.微信读书侧栏`
   - 若提示不是仓库，选 `create a repository`，然后 `Publish repository`
3. 取消 `Keep this code private`，点 `Publish`

## 方案 C：网页上传（最笨但零安装）

1. 先在本目录执行 `Compress-Archive -Path * -DestinationPath ..\dsh-weread.zip -Force`（或用资源管理器右键压缩）
2. GitHub 右上角 `+` → `New repository` → 名字 `dsh-weread-dock` → `Public` → `Create`
3. 在新仓库页点 `uploading an existing file`，把 zip 解压出来的内容拖进去 → `Commit changes`

## 发布之后建议做的三件事

- 仓库 `Settings → General` 里确认是 Public
- 右侧 `About` 加描述和 topics：`weread` `deepseek-harness` `dsh-plugin` `powershell` `reading`
- 在 `README.md` 顶部换成你自己的仓库链接（`git clone` 那一行）

## 关于你机器上那个旧账号

`D:\02.兴趣爱好\.git\config` 里的 remote 指向 `github.com/boninglyu-code/hobby-and-skill`，Windows 凭据管理器里也有一条 `GitHub - https://api.github.com/boninglyu-code`。但：

- 那条凭据**已经失效**（实测 API 返回 401）
- 我不知道 `boninglyu-code` 是不是你的（也可能是别人在这台机器上配的）

如果它就是你，直接用那个账号走方案 A 即可，`-Owner boninglyu-code`。如果不是，用新注册的账号，**不要**动 `D:\02.兴趣爱好` 那个仓库的 remote。

## 提交前请确认

- `.gitignore` 已经排除 `library/`、`*.log`、浏览器 profile——你的阅读数据和登录态不会上传
- 想确认的话，在本目录跑 `dir /s /b | findstr /i library`，应该没有输出

---

## 五、上架 DSH 插件市场（awesome-dsh-plugin）

插件市场（dshmarket / https://awesome-dsh-plugin.com）的名单不在 npm 里，而是这个目录仓的一个 YAML 文件，改完自动同步：

仓库：https://github.com/awesome-dsh-plugin/awesome-dsh-plugin

1. **先有 GitHub 仓库**：仓库名建议 `dsh-weread-dock`（和 npm 包名一致），根目录就是本目录。
   用脚本：`.\publish.ps1 -Owner <你的账号> -Repo dsh-weread-dock -Description "把微信读书侧栏停靠在 DeepSeek Harness 边上"`，
   然后给它打上 `dsh-plugin` 话题（脚本第 4 步已经自动打）。
2. **Fork 目录仓，加一个文件** `data/plugins/<owner>__<repo>.yml`（例如 `boninglyu-code__dsh-weread-dock.yml`）：

```yaml
url: https://github.com/boninglyu-code/dsh-weread-dock
name: boninglyu-code/dsh-weread-dock
category: ui
description:
  en: Docks a WeChat Reading side panel beside DeepSeek Harness and shows your reading stats from local data.
  zh: 把微信读书侧栏停靠在 DeepSeek Harness 窗口边上，并用本地数据生成阅读统计卡片。
# icon: https://raw.githubusercontent.com/boninglyu-code/dsh-weread-dock/main/icon.svg   # 见下方说明，SVG 会被打回
```

3. **提 PR**，标题 `add dsh-weread-dock`，一个 PR 只加一个文件、不要动生成的 README。

审核会检查（都是硬性的）：

- `package.json` 里必须有 `dsh.bundle`（只有 `dsh.client` 不算），本仓库已经带；
- 仓库至少建了 1 天、有 `dsh-plugin` 话题、有真实可跑的代码；
- `description.en` 必须是单行、以句号结尾；
- 图标的 `icon:` 目前只收 GitHub 上的位图（png/jpg/webp），SVG 会被打回——所以上面那行如果想稳过，先放一张 180×180 PNG。

名单更新后，市场里搜索「微信读书」就能装。

## 六、npm（可选）

上和不上都不影响列表。想上：

```powershell
npm login
npm publish        # 包名已经在 package.json 里：dsh-weread-dock
```

发布后要检查 `dist-tags.latest` 和 `dist.tarball` 都不是 0.0.0 占位版本，再用一个干净 profile
`dsh plugin --profile test add dsh-weread-dock` 试装一次。

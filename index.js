/**
 * Host side of dsh-weread-dock.
 *
 * The whole user interface lives in client.js (declared through `dsh.client`).
 * This module only makes sure the local sidecar on 127.0.0.1:19222 is alive, so
 * that installing the plugin is enough: the capsule answers its first click
 * instead of asking the user to run a script by hand.
 *
 * Contract with client.js: the sidecar listens on the loopback interface only,
 * stores everything under %LOCALAPPDATA%\dsh-weread (override with
 * WEREAD_DOCK_HOME), and never sends reading data anywhere.
 *
 * Two ways in: a background retry loop right after DSH starts, and the
 * `/weread-dock/ensure` route that the panel calls when its first request
 * fails — a plugin must never depend on the one launch that happened at boot.
 */
import { spawn } from 'node:child_process'
import { appendFileSync, existsSync, mkdirSync } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { fileURLToPath } from 'node:url'

const PORT = 19222
const HEALTH_URL = `http://127.0.0.1:${PORT}/health`
const SCRIPT = fileURLToPath(new URL('./runtime/weread-dock.ps1', import.meta.url))
const DATA_HOME = process.env.WEREAD_DOCK_HOME
  || join(process.env.LOCALAPPDATA || join(homedir(), 'AppData', 'Local'), 'dsh-weread')

// `powershell.exe` on PATH is usually resolvable, but an Electron child does not
// always inherit the same PATH as an interactive shell — try the absolute path
// that ships with Windows first.
const POWERSHELL = [
  join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'WindowsPowerShell', 'v1.0', 'powershell.exe'),
  'powershell.exe'
]

let claimed = false
let running = null // shared promise: concurrent callers reuse one launch attempt

function log (line) {
  try {
    mkdirSync(DATA_HOME, { recursive: true })
    appendFileSync(join(DATA_HOME, 'plugin.log'), `${new Date().toISOString()}  ${line}\n`)
  } catch {}
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms))

async function healthy (timeout = 1500) {
  try {
    const response = await fetch(HEALTH_URL, { signal: AbortSignal.timeout(timeout), cache: 'no-store' })
    return response.ok
  } catch {
    return false
  }
}

function powershellPath () {
  for (const candidate of POWERSHELL) {
    if (!candidate.includes('\\')) return candidate
    if (existsSync(candidate)) return candidate
  }
  return 'powershell.exe'
}

function launch (args) {
  const exe = powershellPath()
  let child
  try {
    child = spawn(exe, [
      '-NoLogo',
      '-NoProfile',
      '-ExecutionPolicy', 'Bypass',
      '-WindowStyle', 'Hidden',
      '-File', SCRIPT,
      ...args,
      '-DataHome', DATA_HOME
    ], {
      // 不要 detached：带 DETACHED_PROCESS 启动的 PowerShell 会「退出码 0、但一行都没执行」，
      // 看上去像拉起了，实际 19222 永远不监听。这个启动器本身 100ms 就退出，
      // 真正的服务进程由脚本里的 Start-Process 脱离，不需要这里再 detach。
      stdio: 'ignore',
      windowsHide: true
    })
  } catch (error) {
    log(`sidecar spawn threw: ${error && error.message}`)
    return false
  }
  // Without these two listeners a missing interpreter is invisible: spawn fails
  // asynchronously and the only trace is the health check timing out.
  child.on('error', (error) => log(`sidecar spawn failed: ${error && (error.code || error.message)}`))
  child.on('exit', (code) => log(`sidecar launcher exited: ${code}`))
  child.unref()
  return true
}

function stop () {
  try {
    launch(['-Stop'])
    log('sidecar stop requested')
  } catch (error) {
    log(`sidecar stop failed: ${error && error.message}`)
  }
}

/**
 * Start the sidecar if it is not answering, and wait until it does.
 * @param {number} budgetMs how long to keep polling for a healthy answer
 */
async function ensureRunning (budgetMs = 12000) {
  if (await healthy(1200)) return true
  if (!launch(['-Ensure'])) return false
  log('sidecar launch requested')
  const until = Date.now() + budgetMs
  while (Date.now() < until) {
    await sleep(500)
    if (await healthy(800)) {
      log('sidecar ready')
      return true
    }
  }
  return false
}

function ensureShared (budgetMs = 12000) {
  if (!running) {
    running = ensureRunning(budgetMs).finally(() => { running = null })
  }
  return running
}

function routes (webServer) {
  const offs = []
  const send = (res, status, payload) => {
    const body = JSON.stringify(payload)
    res.writeHead(status, { 'content-type': 'application/json; charset=utf-8', 'cache-control': 'no-store' })
    res.end(body)
  }

  for (const path of ['/weread-dock/health', '/weread-dock/status']) {
    offs.push(webServer.register({
      kind: 'exact',
      path,
      handler: async (req, res) => {
        send(res, 200, { ok: await healthy(1200), port: PORT })
      }
    }))
  }

  // The panel's safety net: its own request to 19222 failed, so ask the host to
  // (re)start the sidecar instead of telling the user to restart DSH.
  offs.push(webServer.register({
    kind: 'exact',
    path: '/weread-dock/ensure',
    handler: async (req, res) => {
      const ok = await ensureShared(15000)
      send(res, ok ? 200 : 503, { ok, port: PORT })
    }
  }))

  return () => offs.forEach((off) => { if (typeof off === 'function') off() })
}

/**
 * @param {import('@deepseek-ai/cordis').Context} ctx
 * @param {{ autoStart?: boolean }} [config]
 */
export function apply (ctx, config) {
  if (process.platform !== 'win32') return
  if (config && config.autoStart === false) return

  // Routes are cheap and idempotent, so they are registered even when another
  // copy of the plugin already claimed the sidecar in this process.
  if (!claimed) {
    try {
      const webServer = ctx.get('webServer')
      if (webServer && typeof webServer.register === 'function') {
        ctx.effect(() => routes(webServer), 'dsh-weread-dock routes')
      } else {
        log('webServer unavailable; /weread-dock/ensure disabled')
      }
    } catch (error) {
      log(`route setup failed: ${error && error.message}`)
    }
  }

  if (claimed) return
  claimed = true

  let disposed = false

  if (typeof ctx.effect === 'function') {
    ctx.effect(() => () => {
      disposed = true
      // 关掉插件就该把后台一起关掉：热键监听、控制端口、阅读窗口都收掉，
      // 否则用户会以为「卸载了」，但 Ctrl+Alt+W 还在抢键、19222 还在监听。
      stop()
    })
  }

  // Keep trying for a while: at logon DSH may start before the shell is ready,
  // and the first launch can lose a race with Defender's first-run scan.
  void (async () => {
    for (let attempt = 1; attempt <= 6 && !disposed; attempt++) {
      if (await ensureShared(12000)) return
      if (disposed) return
      log(`sidecar not ready yet (attempt ${attempt}); retrying`)
      await sleep(15000)
    }
    if (!disposed) log('sidecar did not answer; the panel can still call /weread-dock/ensure')
  })()
}

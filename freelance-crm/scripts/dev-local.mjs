import { spawn, spawnSync } from "node:child_process"
import { existsSync, readFileSync } from "node:fs"
import { dirname, resolve } from "node:path"
import { fileURLToPath } from "node:url"

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..")
const localEnvPath = resolve(root, ".env.local")
const requiredUrl = "http://127.0.0.1:54321"
const placeholderKey = "LOCAL_ANON_KEY_HERE"

export function parseEnvFile(text) {
  const values = {}
  const lines = String(text).split(/\r?\n/)
  for (const line of lines) {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith("#")) continue
    const match = trimmed.match(/^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$/)
    if (!match) continue
    let value = match[2].trim()
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1)
    }
    values[match[1]] = value
  }
  return values
}

export function localFrontendEnvError(values) {
  const url = typeof values.VITE_SUPABASE_URL === "string" ? values.VITE_SUPABASE_URL.trim() : ""
  const anonKey = typeof values.VITE_SUPABASE_ANON_KEY === "string" ? values.VITE_SUPABASE_ANON_KEY.trim() : ""

  if (!url) {
    return "Refusing to start. .env.local must set VITE_SUPABASE_URL to http://127.0.0.1:54321. This launcher does not read .env."
  }
  if (url !== requiredUrl) {
    return "Refusing to start. VITE_SUPABASE_URL in .env.local is not the local API URL http://127.0.0.1:54321. Hosted Supabase URLs are rejected. This launcher does not read .env."
  }
  if (!anonKey || anonKey === placeholderKey) {
    return "Refusing to start. .env.local must set VITE_SUPABASE_ANON_KEY to the local anon key. This launcher does not read .env."
  }
  const forbidden = ["SUPABASE_SERVICE_ROLE_KEY", "SERVICE_ROLE_KEY", "resend_api_key", "email_worker_secret"]
  const present = forbidden.filter((name) => typeof values[name] === "string" && values[name].trim())
  if (present.length > 0) {
    return `Refusing to start. .env.local must not contain ${present.join(" or ")}. The browser receives only the local URL and anon key.`
  }
  return null
}

function readLocalEnvFile() {
  if (!existsSync(localEnvPath)) {
    return {
      error:
        "Refusing to start. freelance-crm/.env.local is missing. Copy .env.local.example to .env.local and set the local anon key. This launcher does not read .env.",
    }
  }
  return { values: parseEnvFile(readFileSync(localEnvPath, "utf8")) }
}

function main() {
  const loaded = readLocalEnvFile()
  if (loaded.error) {
    console.error(loaded.error)
    process.exit(1)
  }
  const error = localFrontendEnvError(loaded.values)
  if (error) {
    console.error(error)
    process.exit(1)
  }

  const cors = spawnSync("python3", [resolve(root, "scripts/apply-local-kong-cors.py")], {
    cwd: root,
    encoding: "utf8",
  })
  if (cors.status !== 0) {
    console.error((cors.stderr || cors.stdout || "Local Kong CORS allowlist could not be applied.").trim())
    process.exit(1)
  }

  const viteBin = resolve(root, "node_modules/vite/bin/vite.js")
  const child = spawn(process.execPath, [viteBin, "--host", "127.0.0.1"], {
    cwd: root,
    stdio: "inherit",
    env: {
      ...process.env,
      VITE_SUPABASE_URL: requiredUrl,
      VITE_SUPABASE_ANON_KEY: loaded.values.VITE_SUPABASE_ANON_KEY.trim(),
      ...(loaded.values.VITE_GOOGLE_CLIENT_ID
        ? { VITE_GOOGLE_CLIENT_ID: loaded.values.VITE_GOOGLE_CLIENT_ID.trim() }
        : {}),
    },
  })
  child.on("exit", (code, signal) => {
    if (signal) process.kill(process.pid, signal)
    process.exit(code ?? 1)
  })
}

const entry = process.argv[1] ? resolve(process.argv[1]) : ""
if (entry === fileURLToPath(import.meta.url)) main()

import { randomBytes } from "node:crypto"
import { existsSync, readFileSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { dirname, resolve } from "node:path"
import { fileURLToPath } from "node:url"

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..")
const configPath = resolve(root, "supabase/local/livekit.local.yaml")
const envPath = resolve(root, "supabase/local/livekit.local.env")
const image = "livekit/livekit-server:v1.14.1"
const container = "freelance-crm-livekit-local"

function parseEnv(text) {
  const values = {}
  for (const line of String(text).split(/\r?\n/)) {
    const trimmed = line.trim()
    if (!trimmed || trimmed.startsWith("#")) continue
    const index = trimmed.indexOf("=")
    if (index < 1) continue
    values[trimmed.slice(0, index)] = trimmed.slice(index + 1)
  }
  return values
}

function ensureLocalSecrets() {
  if (existsSync(envPath) && existsSync(configPath)) {
    return parseEnv(readFileSync(envPath, "utf8"))
  }
  const apiKey = `crmlocal${randomBytes(8).toString("hex")}`
  const apiSecret = randomBytes(32).toString("hex")
  writeFileSync(
    envPath,
    [
      "LIVEKIT_URL=http://127.0.0.1:7880",
      "LIVEKIT_WS_URL=ws://127.0.0.1:7880",
      `LIVEKIT_API_KEY=${apiKey}`,
      `LIVEKIT_API_SECRET=${apiSecret}`,
      "",
    ].join("\n"),
    { mode: 0o600 },
  )
  writeFileSync(
    configPath,
    `port: 7880
bind_addresses:
  - "0.0.0.0"
rtc:
  tcp_port: 7881
  udp_port: 7882
  use_external_ip: false
  node_ip: 127.0.0.1
keys:
  ${apiKey}: ${apiSecret}
webhook:
  api_key: ${apiKey}
  urls:
    - http://host.docker.internal:54321/functions/v1/livekit-webhook
token_revocation:
  enabled: true
  ttl: 11m10s
`,
    { mode: 0o600 },
  )
  return parseEnv(readFileSync(envPath, "utf8"))
}

function run(command, args) {
  const result = spawnSync(command, args, { encoding: "utf8" })
  if (result.status !== 0) {
    throw new Error((result.stderr || result.stdout || `${command} failed`).trim())
  }
  return result.stdout.trim()
}

ensureLocalSecrets()

const existing = spawnSync("docker", ["ps", "-a", "--format", "{{.Names}}"], { encoding: "utf8" })
if ((existing.stdout || "").split("\n").includes(container)) {
  spawnSync("docker", ["rm", "-f", container], { encoding: "utf8" })
}

run("docker", ["pull", image])
run("docker", [
  "run",
  "-d",
  "--name",
  container,
  "--restart",
  "unless-stopped",
  "--stop-timeout",
  "0",
  "-p",
  "127.0.0.1:17891:7880",
  "-p",
  "127.0.0.1:7881:7881",
  "-p",
  "127.0.0.1:7882:7882/udp",
  "-v",
  `${configPath}:/etc/livekit.yaml:ro`,
  image,
  "--config",
  "/etc/livekit.yaml",
])

console.log("Local LiveKit is starting on 127.0.0.1:17891.")

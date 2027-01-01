import { createPrivateKey, sign } from "node:crypto"
import { githubConfigured, githubPaged, githubRequest, installationIncludesRepository } from "./githubClient.js"

type GitHubEnv = {
  GITHUB_APP_ID?: string
  GITHUB_APP_INSTALLATION_ID?: string
  GITHUB_APP_PRIVATE_KEY?: string
}

let cachedToken = ""
let cachedUntil = 0

function pemFromEnv(raw: string) {
  return raw.includes("\\n") ? raw.replace(/\\n/g, "\n") : raw
}

function base64url(value: Uint8Array | string) {
  const bytes = typeof value === "string" ? new TextEncoder().encode(value) : value
  let binary = ""
  for (const byte of bytes) binary += String.fromCharCode(byte)
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "")
}

export function readGitHubEnv(): GitHubEnv {
  return {
    GITHUB_APP_ID: Deno.env.get("GITHUB_APP_ID") ?? "",
    GITHUB_APP_INSTALLATION_ID: Deno.env.get("GITHUB_APP_INSTALLATION_ID") ?? "",
    GITHUB_APP_PRIVATE_KEY: Deno.env.get("GITHUB_APP_PRIVATE_KEY") ?? "",
  }
}

export function createAppJwt(appId: string, privateKey: string) {
  const now = Math.floor(Date.now() / 1000)
  const header = base64url(JSON.stringify({ alg: "RS256", typ: "JWT" }))
  const payload = base64url(JSON.stringify({ iat: now - 30, exp: now + 540, iss: appId }))
  const data = `${header}.${payload}`
  const key = createPrivateKey(pemFromEnv(privateKey))
  const signature = sign("RSA-SHA256", new TextEncoder().encode(data), key)
  return `${data}.${base64url(signature)}`
}

export async function installationToken() {
  const env = readGitHubEnv()
  if (!githubConfigured(env)) return { ok: false as const, code: "not_configured" }
  if (cachedToken && Date.now() < cachedUntil) return { ok: true as const, token: cachedToken }

  const jwt = createAppJwt(String(env.GITHUB_APP_ID).trim(), String(env.GITHUB_APP_PRIVATE_KEY))
  const installationId = String(env.GITHUB_APP_INSTALLATION_ID).trim()
  if (!/^[0-9]{1,20}$/.test(installationId)) return { ok: false as const, code: "not_configured" }

  const response = await fetch(`https://api.github.com/app/installations/${installationId}/access_tokens`, {
    method: "POST",
    redirect: "manual",
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${jwt}`,
      "X-GitHub-Api-Version": "2022-11-28",
      "User-Agent": "freelance-crm-github-sync",
    },
  })
  if (response.status === 401 || response.status === 403 || response.status === 404) {
    return { ok: false as const, code: "authorization_required" }
  }
  if (!response.ok) return { ok: false as const, code: "provider_unavailable" }
  const body = await response.json().catch(() => null)
  const token = typeof body?.token === "string" ? body.token : ""
  if (!token) return { ok: false as const, code: "authorization_required" }
  cachedToken = token
  cachedUntil = Date.now() + 50 * 60 * 1000
  return { ok: true as const, token }
}

export async function assertInstallationRepository(owner: string, repo: string, token: string) {
  const repositories: Array<{ full_name?: string }> = []
  let nextPath: string | null = "/installation/repositories?per_page=100"
  for (let page = 0; page < 5 && nextPath; page += 1) {
    const listed = await githubRequest(nextPath, { token })
    if (!listed.ok) return listed
    const rows = Array.isArray(listed.data?.repositories) ? listed.data.repositories : null
    if (!rows) return { ok: false as const, code: "sync_failed" }
    repositories.push(...rows)
    const link = listed.headers?.get?.("link") || ""
    const match = link.match(/<([^>]+)>;\s*rel="next"/)
    if (!match) {
      nextPath = null
      break
    }
    try {
      const nextUrl = new URL(match[1])
      if (nextUrl.origin !== "https://api.github.com") return { ok: false as const, code: "unsafe_identity" }
      nextPath = `${nextUrl.pathname}${nextUrl.search}`
    } catch {
      return { ok: false as const, code: "unsafe_identity" }
    }
  }
  if (!installationIncludesRepository(repositories, owner, repo)) return { ok: false as const, code: "not_found" }
  return { ok: true as const }
}

export async function readRepository(owner: string, repo: string, token: string) {
  return githubRequest(`/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}`, { token })
}

export async function resolveConnectedRepository(
  owner: string,
  repo: string,
  repoId: number | null | undefined,
  token: string,
) {
  const allowed = await assertInstallationRepository(owner, repo, token)
  const metadata = allowed.ok ? await readRepository(owner, repo, token) : allowed
  if (allowed.ok && metadata.ok) {
    if (repoId && Number(metadata.data?.id) !== Number(repoId)) {
      return { ok: false as const, code: "not_found" }
    }
    return { ok: true as const, owner, repo, metadata }
  }

  if (!repoId) return metadata.ok === false ? metadata : allowed

  const byId = await githubRequest(`/repositories/${Number(repoId)}`, { token })
  if (!byId.ok) return byId
  const nextOwner = String(byId.data?.owner?.login || "")
  const nextRepo = String(byId.data?.name || "")
  if (!nextOwner || !nextRepo) return { ok: false as const, code: "not_found" }
  if (Number(byId.data?.id) !== Number(repoId)) return { ok: false as const, code: "not_found" }

  const allowedNext = await assertInstallationRepository(nextOwner, nextRepo, token)
  if (!allowedNext.ok) return allowedNext
  const metadataNext = await readRepository(nextOwner, nextRepo, token)
  if (!metadataNext.ok) return metadataNext
  if (Number(metadataNext.data?.id) !== Number(repoId)) return { ok: false as const, code: "not_found" }
  return { ok: true as const, owner: nextOwner, repo: nextRepo, metadata: metadataNext }
}

export async function readRepositoryActivity(owner: string, repo: string, token: string) {
  const commits = await githubPaged(`/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/commits?per_page=100`, { token })
  if (!commits.ok) return commits
  const pulls = await githubPaged(`/repos/${encodeURIComponent(owner)}/${encodeURIComponent(repo)}/pulls?state=all&per_page=100`, { token })
  if (!pulls.ok) return pulls
  return { ok: true as const, commits: commits.data, pulls: pulls.data }
}

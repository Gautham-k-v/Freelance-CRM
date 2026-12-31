const GITHUB_API_ORIGIN = "https://api.github.com"
const DEFAULT_TIMEOUT_MS = 8000
const MAX_PAGES = 5

export function githubConfigured(env = {}) {
  return Boolean(String(env.GITHUB_APP_ID || "").trim() && String(env.GITHUB_APP_INSTALLATION_ID || "").trim() && String(env.GITHUB_APP_PRIVATE_KEY || "").trim())
}

export function installationIncludesRepository(repositories, owner, repo) {
  const wanted = `${owner}/${repo}`.toLowerCase()
  return (repositories || []).some((item) => String(item?.full_name || "").toLowerCase() === wanted)
}

export function trustedGitHubUrl(path) {
  const clean = String(path || "")
  if (!clean.startsWith("/") || clean.startsWith("//") || clean.includes("://") || clean.includes("\\")) return null
  return `${GITHUB_API_ORIGIN}${clean}`
}

export function parseGitHubRepositoryIdentity(input) {
  const raw = String(input ?? "").trim()
  if (!raw || raw.includes("\\") || raw.includes("..") || raw.includes("@") || raw.includes(" ")) {
    return { ok: false, code: "unsafe_identity" }
  }
  let owner
  let repo
  if (/^https:\/\/github\.com\//i.test(raw)) {
    let url
    try {
      url = new URL(raw)
    } catch {
      return { ok: false, code: "unsafe_identity" }
    }
    if (url.protocol !== "https:" || url.hostname !== "github.com" || url.username || url.password || url.search || url.hash) {
      return { ok: false, code: "unsafe_identity" }
    }
    const parts = url.pathname.replace(/\/+$/, "").split("/").filter(Boolean)
    if (parts.length !== 2) return { ok: false, code: "unsafe_identity" }
    owner = parts[0]
    repo = parts[1].replace(/\.git$/i, "")
  } else if (/^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(raw)) {
    const parts = raw.split("/")
    owner = parts[0]
    repo = parts[1].replace(/\.git$/i, "")
  } else {
    return { ok: false, code: "unsafe_identity" }
  }
  if (!/^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/.test(owner) || owner.includes("--")) {
    return { ok: false, code: "unsafe_identity" }
  }
  if (!/^[A-Za-z0-9._-]{1,100}$/.test(repo) || repo === "." || repo === "..") {
    return { ok: false, code: "unsafe_identity" }
  }
  return { ok: true, owner, repo, htmlUrl: `https://github.com/${owner}/${repo}` }
}

export function sanitizeGitHubTitle(value) {
  const firstLine = String(value ?? "").replace(/<[^>]*>/g, " ").replace(/\r\n/g, "\n").split("\n")[0] || ""
  const collapsed = firstLine.replace(/\s+/g, " ").trim()
  return (collapsed || "Untitled GitHub activity").slice(0, 500)
}

export function sanitizeGitHubAuthor(value) {
  return String(value ?? "").replace(/<[^>]*>/g, " ").replace(/@/g, "").replace(/\s+/g, " ").trim().slice(0, 120)
}

export function classifyGitHubFailure(status, bodyCode) {
  if (status === 401 || status === 403) return bodyCode === "rate_limited" ? "rate_limited" : "authorization_required"
  if (status === 404) return "not_found"
  if (status === 429) return "rate_limited"
  if (status >= 500) return "provider_unavailable"
  return "sync_failed"
}

function sleep(ms) {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

export async function githubRequest(path, { token, fetchImpl = fetch, timeoutMs = DEFAULT_TIMEOUT_MS, retries = 2 } = {}) {
  const url = trustedGitHubUrl(path)
  if (!url) return { ok: false, code: "unsafe_identity" }

  let attempt = 0
  while (attempt <= retries) {
    const controller = new AbortController()
    const timer = setTimeout(() => controller.abort(), timeoutMs)
    try {
      const response = await fetchImpl(url, {
        method: "GET",
        redirect: "manual",
        signal: controller.signal,
        headers: {
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
          "User-Agent": "freelance-crm-github-sync",
          ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
      })
      clearTimeout(timer)
      if (response.status >= 300 && response.status < 400) {
        return { ok: false, code: "unsafe_identity", status: response.status }
      }
      const finalUrl = response.url || url
      if (!finalUrl.startsWith(`${GITHUB_API_ORIGIN}/`)) {
        return { ok: false, code: "unsafe_identity", status: response.status }
      }
      if (response.status === 429 || response.status === 403) {
        const remaining = response.headers.get("x-ratelimit-remaining")
        const retryAfter = Number(response.headers.get("retry-after") || "0")
        if (response.status === 429 || remaining === "0") {
          if (attempt < retries && retryAfter > 0 && retryAfter <= 2) {
            await sleep(retryAfter * 1000)
            attempt += 1
            continue
          }
          return { ok: false, code: "rate_limited", status: response.status }
        }
      }
      if (response.status >= 500 && attempt < retries) {
        await sleep(200 * (attempt + 1))
        attempt += 1
        continue
      }
      const text = await response.text()
      let data = null
      try {
        data = text ? JSON.parse(text) : null
      } catch {
        return { ok: false, code: "sync_failed", status: response.status }
      }
      if (!response.ok) {
        return { ok: false, code: classifyGitHubFailure(response.status), status: response.status, data }
      }
      return { ok: true, status: response.status, data, headers: response.headers }
    } catch (error) {
      clearTimeout(timer)
      if (attempt < retries) {
        attempt += 1
        continue
      }
      return { ok: false, code: error?.name === "AbortError" ? "timeout" : "provider_unavailable" }
    }
  }
  return { ok: false, code: "provider_unavailable" }
}

export async function githubPaged(path, options = {}) {
  const items = []
  let nextPath = path
  for (let page = 0; page < MAX_PAGES && nextPath; page += 1) {
    const result = await githubRequest(nextPath, options)
    if (!result.ok) return result
    if (!Array.isArray(result.data)) return { ok: false, code: "sync_failed" }
    items.push(...result.data)
    const link = result.headers?.get?.("link") || ""
    const match = link.match(/<([^>]+)>;\s*rel="next"/)
    if (!match) break
    try {
      const nextUrl = new URL(match[1])
      if (nextUrl.origin !== GITHUB_API_ORIGIN) return { ok: false, code: "unsafe_identity" }
      nextPath = `${nextUrl.pathname}${nextUrl.search}`
    } catch {
      return { ok: false, code: "unsafe_identity" }
    }
  }
  return { ok: true, data: items }
}

export function mapCommitActivity(owner, repo, commit) {
  const sha = String(commit?.sha || "")
  if (!/^[0-9A-Fa-f]{7,64}$/.test(sha)) return null
  return {
    activity_type: "commit",
    github_id: sha,
    title: sanitizeGitHubTitle(commit?.commit?.message),
    author_name: sanitizeGitHubAuthor(commit?.author?.login || commit?.commit?.author?.name || ""),
    activity_at: commit?.commit?.committer?.date || commit?.commit?.author?.date || null,
    html_url: `https://github.com/${owner}/${repo}/commit/${sha}`,
    pull_request_state: null,
  }
}

export function mapPullRequestActivity(owner, repo, pull) {
  const number = Number(pull?.number)
  if (!Number.isInteger(number) || number < 1) return null
  const merged = Boolean(pull?.merged_at)
  const state = merged ? "merged" : pull?.state === "closed" ? "closed" : "open"
  return {
    activity_type: "pull_request",
    github_id: String(number),
    title: sanitizeGitHubTitle(pull?.title),
    author_name: sanitizeGitHubAuthor(pull?.user?.login || ""),
    activity_at: pull?.updated_at || pull?.created_at || null,
    html_url: `https://github.com/${owner}/${repo}/pull/${number}`,
    pull_request_state: state,
  }
}

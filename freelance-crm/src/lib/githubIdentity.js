const OWNER_PATTERN = /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?$/
const REPO_PATTERN = /^[A-Za-z0-9._-]{1,100}$/

export function parseGitHubRepositoryIdentity(input) {
  const raw = String(input ?? "").trim()
  if (!raw) return { ok: false, message: "Enter a GitHub repository as owner/name or https://github.com/owner/name." }
  if (raw.includes("\\") || raw.includes("..") || raw.includes("@") || raw.includes(" ")) {
    return { ok: false, message: "That repository identity is not a safe GitHub owner and name." }
  }

  let owner
  let repo
  if (/^https:\/\/github\.com\//i.test(raw)) {
    let url
    try {
      url = new URL(raw)
    } catch {
      return { ok: false, message: "That GitHub URL is not valid." }
    }
    if (url.protocol !== "https:" || url.hostname !== "github.com" || url.username || url.password || url.search || url.hash) {
      return { ok: false, message: "Only canonical https://github.com/owner/name URLs are accepted." }
    }
    const parts = url.pathname.replace(/\/+$/, "").split("/").filter(Boolean)
    if (parts.length !== 2) return { ok: false, message: "Enter a repository URL, not a commit, branch, or extra path." }
    owner = parts[0]
    repo = parts[1].replace(/\.git$/i, "")
  } else if (/^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/.test(raw)) {
    const parts = raw.split("/")
    owner = parts[0]
    repo = parts[1].replace(/\.git$/i, "")
  } else {
    return { ok: false, message: "Only github.com repository identities are accepted." }
  }

  if (!OWNER_PATTERN.test(owner) || owner.includes("--")) {
    return { ok: false, message: "The GitHub owner name is not valid." }
  }
  if (!REPO_PATTERN.test(repo) || repo === "." || repo === "..") {
    return { ok: false, message: "The GitHub repository name is not valid." }
  }

  return {
    ok: true,
    owner,
    repo,
    htmlUrl: `https://github.com/${owner}/${repo}`,
  }
}

export function githubApiUrl(path) {
  const clean = String(path ?? "")
  if (!clean.startsWith("/") || clean.startsWith("//") || clean.includes("://") || clean.includes("\\")) {
    return null
  }
  return `https://api.github.com${clean}`
}

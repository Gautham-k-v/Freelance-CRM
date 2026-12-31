function stripTags(value) {
  return String(value ?? "").replace(/<[^>]*>/g, " ")
}

export function sanitizeGitHubTitle(value) {
  const firstLine = stripTags(value).replace(/\r\n/g, "\n").split("\n")[0] || ""
  const collapsed = firstLine.replace(/\s+/g, " ").trim()
  if (!collapsed) return "Untitled GitHub activity"
  return collapsed.slice(0, 500)
}

export function sanitizeGitHubAuthor(value) {
  const cleaned = stripTags(value).replace(/@/g, "").replace(/\s+/g, " ").trim()
  return cleaned.slice(0, 120)
}

export function sanitizeGitHubError(code) {
  if (code === "not_configured") return "GitHub App credentials are not configured on the server."
  if (code === "authorization_required") return "GitHub authorization is required before this repository can be synchronized."
  if (code === "rate_limited") return "GitHub rate-limited this synchronization. Try again later."
  if (code === "not_found") return "The connected GitHub repository was not found or is no longer authorized."
  if (code === "revoked") return "GitHub App installation access was revoked."
  if (code === "disconnected") return "This project is disconnected from GitHub."
  if (code === "conflict") return "Another synchronization is already running for this project."
  return "GitHub synchronization failed."
}

export function clientSafeActivitySummary(row) {
  const type = row?.activity_type === "pull_request" ? "Pull request" : "Commit"
  return `${type}: ${sanitizeGitHubTitle(row?.title)}`
}

import { describe, expect, it } from "vitest"
import { githubApiUrl, parseGitHubRepositoryIdentity } from "../lib/githubIdentity.js"
import { clientSafeActivitySummary, sanitizeGitHubAuthor, sanitizeGitHubTitle } from "../lib/githubSanitize.js"

describe("GitHub repository identity", () => {
  it("accepts canonical owner/name and https GitHub URLs", () => {
    expect(parseGitHubRepositoryIdentity("Gautham-k-v/Freelance-CRM")).toMatchObject({
      ok: true,
      owner: "Gautham-k-v",
      repo: "Freelance-CRM",
      htmlUrl: "https://github.com/Gautham-k-v/Freelance-CRM",
    })
    expect(parseGitHubRepositoryIdentity("https://github.com/octocat/Hello-World.git").ok).toBe(true)
  })

  it("rejects unsafe hosts, extra paths, and traversal", () => {
    expect(parseGitHubRepositoryIdentity("http://github.com/octocat/Hello-World").ok).toBe(false)
    expect(parseGitHubRepositoryIdentity("https://api.github.com/repos/octocat/Hello-World").ok).toBe(false)
    expect(parseGitHubRepositoryIdentity("https://github.com/octocat/Hello-World/commit/abc").ok).toBe(false)
    expect(parseGitHubRepositoryIdentity("https://evil.example/octocat/Hello-World").ok).toBe(false)
    expect(parseGitHubRepositoryIdentity("octocat/../secret").ok).toBe(false)
    expect(parseGitHubRepositoryIdentity("https://github.com/octocat/Hello-World?tab=readme").ok).toBe(false)
  })

  it("builds API URLs only on the trusted GitHub API origin", () => {
    expect(githubApiUrl("/repos/octocat/Hello-World")).toBe("https://api.github.com/repos/octocat/Hello-World")
    expect(githubApiUrl("https://evil.example/steal")).toBeNull()
    expect(githubApiUrl("//evil.example")).toBeNull()
  })
})

describe("GitHub activity sanitization", () => {
  it("renders untrusted titles as plain text and strips emails from author names", () => {
    expect(sanitizeGitHubTitle("<script>alert(1)</script>Fix login")).toBe("alert(1) Fix login")
    expect(sanitizeGitHubAuthor("Dev <dev@example.invalid>")).toBe("Dev")
    expect(sanitizeGitHubAuthor("dev@example.invalid")).toBe("devexample.invalid")
    expect(clientSafeActivitySummary({ activity_type: "commit", title: "Ship receipts" })).toBe("Commit: Ship receipts")
  })
})

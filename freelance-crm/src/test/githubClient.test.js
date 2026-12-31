import { describe, expect, it, vi } from "vitest"
import {
  classifyGitHubFailure,
  githubPaged,
  githubRequest,
  installationIncludesRepository,
  mapCommitActivity,
  mapPullRequestActivity,
  parseGitHubRepositoryIdentity,
  trustedGitHubUrl,
} from "../../supabase/functions/_shared/githubClient.js"

describe("trusted GitHub client", () => {
  it("rejects arbitrary API hosts and unsafe identities", () => {
    expect(trustedGitHubUrl("/repos/octocat/Hello-World")).toBe("https://api.github.com/repos/octocat/Hello-World")
    expect(trustedGitHubUrl("https://evil.example/repos")).toBeNull()
    expect(parseGitHubRepositoryIdentity("https://gist.github.com/octocat/1").ok).toBe(false)
  })

  it("classifies permanent and retryable provider failures", () => {
    expect(classifyGitHubFailure(401)).toBe("authorization_required")
    expect(classifyGitHubFailure(403)).toBe("authorization_required")
    expect(classifyGitHubFailure(404)).toBe("not_found")
    expect(classifyGitHubFailure(429)).toBe("rate_limited")
    expect(classifyGitHubFailure(503)).toBe("provider_unavailable")
  })

  it("matches installation repositories after a simulated rename", () => {
    expect(installationIncludesRepository([{ full_name: "octocat/Hello-World-Renamed" }], "octocat", "Hello-World")).toBe(false)
    expect(installationIncludesRepository([{ full_name: "octocat/Hello-World-Renamed" }], "octocat", "Hello-World-Renamed")).toBe(true)
  })

  it("does not follow redirects off the trusted API origin", async () => {
    const fetchImpl = vi.fn(async () => ({
      ok: false,
      status: 302,
      url: "https://evil.example/steal",
      headers: { get: () => null },
      text: async () => "",
    }))
    const result = await githubRequest("/repos/octocat/Hello-World", { fetchImpl, retries: 0 })
    expect(result.ok).toBe(false)
    expect(result.code).toBe("unsafe_identity")
  })

  it("maps sanitized commit and pull request metadata without file contents", () => {
    expect(mapCommitActivity("octocat", "Hello-World", {
      sha: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      commit: { message: "<script>x</script>Fix login\n\nbody", author: { name: "Dev", email: "dev@example.invalid", date: "2026-12-01T00:00:00Z" } },
      author: { login: "devuser" },
    })).toMatchObject({
      github_id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      title: "x Fix login",
      author_name: "devuser",
    })
    expect(mapPullRequestActivity("octocat", "Hello-World", {
      number: 17,
      title: "Add receipts",
      state: "closed",
      merged_at: "2026-12-02T00:00:00Z",
      updated_at: "2026-12-02T00:00:00Z",
      user: { login: "devuser" },
    })).toMatchObject({ github_id: "17", pull_request_state: "merged" })
  })

  it("accepts only repositories returned by the installation listing", () => {
    const repositories = [{ full_name: "Gautham-k-v/Freelance-CRM" }]
    expect(installationIncludesRepository(repositories, "Gautham-k-v", "Freelance-CRM")).toBe(true)
    expect(installationIncludesRepository(repositories, "octocat", "Hello-World")).toBe(false)
  })

  it("stops pagination when the next link leaves api.github.com", async () => {
    const fetchImpl = vi.fn(async () => ({
      ok: true,
      status: 200,
      url: "https://api.github.com/repos/octocat/Hello-World/commits?page=1",
      headers: { get: (name) => (name === "link" ? '<https://evil.example/page2>; rel="next"' : null) },
      text: async () => "[]",
    }))
    const result = await githubPaged("/repos/octocat/Hello-World/commits?per_page=100", { fetchImpl, retries: 0 })
    expect(result.ok).toBe(false)
    expect(result.code).toBe("unsafe_identity")
  })
})

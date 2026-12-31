import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { assertInstallationRepository, installationToken, readRepository, readRepositoryActivity } from "../_shared/githubApp.ts"
import { mapCommitActivity, mapPullRequestActivity, parseGitHubRepositoryIdentity } from "../_shared/githubClient.js"

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  })
}

function sanitizedError(code: string) {
  if (code === "not_configured") return "GitHub App credentials are not configured on the server."
  if (code === "authorization_required") return "GitHub authorization is required before this repository can be synchronized."
  if (code === "rate_limited") return "GitHub rate-limited this request. Try again later."
  if (code === "not_found") return "The GitHub repository was not found or is no longer authorized."
  if (code === "unsafe_identity") return "Only a canonical GitHub repository identity is accepted."
  if (code === "conflict") return "Another synchronization is already running for this project."
  if (code === "disconnected") return "This project is disconnected from GitHub."
  return "The GitHub request failed."
}

Deno.serve((request) => withBrowserCors(request, () => handleGitHubProject(request)))

async function handleGitHubProject(request: Request) {
  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const sessionToken = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(sessionToken)
    if (userError || !userData.user) return json({ error: "Sign in before managing GitHub integration." }, 401)

    const adminCheck = await caller.rpc("is_admin")
    if (adminCheck.error || adminCheck.data !== true) {
      return json({ error: "Only an active administrator can manage GitHub integration." }, 403)
    }

    const body = await request.json().catch(() => ({}))
    const action = typeof body?.action === "string" ? body.action : ""
    const projectId = Number(body?.projectId)
    if (!Number.isInteger(projectId) || projectId <= 0) return json({ error: "A project identifier is required." }, 400)

    if (action === "connect" || action === "change" || action === "verify") {
      const identity = parseGitHubRepositoryIdentity(body?.repository)
      if (!identity.ok) return json({ error: sanitizedError("unsafe_identity") }, 400)
      const auth = await installationToken()
      if (!auth.ok) return json({ error: sanitizedError(auth.code), code: auth.code }, auth.code === "not_configured" ? 503 : 403)
      const allowed = await assertInstallationRepository(identity.owner, identity.repo, auth.token)
      if (!allowed.ok) return json({ error: sanitizedError(allowed.code), code: allowed.code }, allowed.code === "not_found" ? 404 : 502)
      const repo = await readRepository(identity.owner, identity.repo, auth.token)
      if (!repo.ok) return json({ error: sanitizedError(repo.code), code: repo.code }, repo.code === "not_found" ? 404 : 502)
      const repoId = Number(repo.data?.id)
      const fullName = String(repo.data?.full_name || "")
      const [owner, name] = fullName.split("/")
      if (!repoId || !owner || !name) return json({ error: "GitHub returned an unexpected repository identity." }, 502)
      if (action === "verify") {
        return json({ ok: true, owner, repo: name, githubRepoId: repoId, private: Boolean(repo.data?.private) })
      }
      const connected = await caller.rpc("github_connect_project", {
        p_project_id: projectId,
        p_owner: owner,
        p_repo_name: name,
        p_github_repo_id: repoId,
      })
      if (connected.error) return json({ error: "The repository connection could not be saved." }, 400)
      return json({ ok: true, connection: connected.data })
    }

    if (action === "disconnect") {
      const disconnected = await caller.rpc("github_disconnect_project", { p_project_id: projectId })
      if (disconnected.error) return json({ error: "The repository could not be disconnected." }, 400)
      return json({ ok: true, connection: disconnected.data })
    }

    if (action === "sync") {
      const claimed = await caller.rpc("github_claim_project_sync", { p_project_id: projectId })
      if (claimed.error) {
        const message = String(claimed.error.message || "")
        if (message.includes("already running")) return json({ error: sanitizedError("conflict"), code: "conflict" }, 409)
        if (message.includes("disconnected")) return json({ error: sanitizedError("disconnected"), code: "disconnected" }, 409)
        return json({ error: "Synchronization could not be started." }, 400)
      }
      const connection = claimed.data
      const auth = await installationToken()
      if (!auth.ok) {
        await caller.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: auth.code })
        return json({ error: sanitizedError(auth.code), code: auth.code }, auth.code === "not_configured" ? 503 : 403)
      }

      let owner = connection.owner
      let repoName = connection.repo_name
      const allowed = await assertInstallationRepository(owner, repoName, auth.token)
      if (!allowed.ok) {
        await caller.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: allowed.code })
        return json({ error: sanitizedError(allowed.code), code: allowed.code }, allowed.code === "not_found" ? 404 : 502)
      }
      const metadata = await readRepository(owner, repoName, auth.token)
      if (!metadata.ok && connection.github_repo_id) {
        const byId = await githubRequestById(connection.github_repo_id, auth.token)
        if (byId.ok) {
          owner = String(byId.data?.owner?.login || owner)
          repoName = String(byId.data?.name || repoName)
        }
      } else if (metadata.ok) {
        owner = String(metadata.data?.owner?.login || owner)
        repoName = String(metadata.data?.name || repoName)
        if (connection.github_repo_id && Number(metadata.data?.id) !== Number(connection.github_repo_id)) {
          await caller.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: "not_found" })
          return json({ error: sanitizedError("not_found"), code: "not_found" }, 404)
        }
      }
      const allowedAfterLookup = await assertInstallationRepository(owner, repoName, auth.token)
      if (!allowedAfterLookup.ok) {
        await caller.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: allowedAfterLookup.code })
        return json({ error: sanitizedError(allowedAfterLookup.code), code: allowedAfterLookup.code }, allowedAfterLookup.code === "not_found" ? 404 : 502)
      }
      if (!metadata.ok && !connection.github_repo_id) {
        await caller.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: metadata.code })
        return json({ error: sanitizedError(metadata.code), code: metadata.code }, 502)
      }

      const activity = await readRepositoryActivity(owner, repoName, auth.token)
      if (!activity.ok) {
        await caller.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: activity.code })
        return json({ error: sanitizedError(activity.code), code: activity.code }, 502)
      }

      for (const commit of activity.commits || []) {
        const mapped = mapCommitActivity(owner, repoName, commit)
        if (!mapped?.activity_at) continue
        await caller.rpc("github_upsert_activity", {
          p_project_id: projectId,
          p_activity_type: mapped.activity_type,
          p_github_id: mapped.github_id,
          p_title: mapped.title,
          p_author_name: mapped.author_name,
          p_activity_at: mapped.activity_at,
          p_html_url: mapped.html_url,
          p_pull_request_state: mapped.pull_request_state,
        })
      }
      for (const pull of activity.pulls || []) {
        const mapped = mapPullRequestActivity(owner, repoName, pull)
        if (!mapped?.activity_at) continue
        await caller.rpc("github_upsert_activity", {
          p_project_id: projectId,
          p_activity_type: mapped.activity_type,
          p_github_id: mapped.github_id,
          p_title: mapped.title,
          p_author_name: mapped.author_name,
          p_activity_at: mapped.activity_at,
          p_html_url: mapped.html_url,
          p_pull_request_state: mapped.pull_request_state,
        })
      }

      const finished = await caller.rpc("github_finish_project_sync", {
        p_project_id: projectId,
        p_owner: owner,
        p_repo_name: repoName,
        p_github_repo_id: connection.github_repo_id,
      })
      if (finished.error) return json({ error: "Synchronization finished with a storage error." }, 500)
      return json({ ok: true, connection: finished.data })
    }

    return json({ error: "That GitHub action is not supported." }, 400)
  } catch {
    return json({ error: "The GitHub request failed." }, 500)
  }
}

async function githubRequestById(repoId: number, token: string) {
  const { githubRequest } = await import("../_shared/githubClient.js")
  return githubRequest(`/repositories/${repoId}`, { token })
}

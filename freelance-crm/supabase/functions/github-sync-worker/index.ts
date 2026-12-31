import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { assertInstallationRepository, installationToken, readRepository, readRepositoryActivity } from "../_shared/githubApp.ts"
import { mapCommitActivity, mapPullRequestActivity } from "../_shared/githubClient.js"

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

async function secretsMatch(left: string, right: string) {
  const encoder = new TextEncoder()
  const leftBytes = encoder.encode(left)
  const rightBytes = encoder.encode(right)
  if (leftBytes.length !== rightBytes.length) return false
  let diff = 0
  for (let index = 0; index < leftBytes.length; index += 1) diff |= leftBytes[index] ^ rightBytes[index]
  return diff === 0
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "This worker only accepts POST." }, 405)
  const workerSecret = (Deno.env.get("github_sync_secret") ?? "").trim()
  const presented = (request.headers.get("x-github-sync-secret") ?? "").trim()
  if (!workerSecret || !presented || !(await secretsMatch(presented, workerSecret))) {
    return json({ error: "The GitHub worker request was not authorized." }, 401)
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  })

  const claimed = await admin.rpc("claim_github_sync_jobs", { p_limit: 2 })
  if (claimed.error) return json({ error: "GitHub jobs could not be claimed." }, 500)
  const connections = Array.isArray(claimed.data) ? claimed.data : []
  let synchronized = 0

  for (const connection of connections) {
    const projectId = connection.project_id
    try {
      const auth = await installationToken()
      if (!auth.ok) {
        await admin.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: auth.code })
        continue
      }
      const allowed = await assertInstallationRepository(connection.owner, connection.repo_name, auth.token)
      if (!allowed.ok) {
        await admin.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: allowed.code })
        continue
      }
      const metadata = await readRepository(connection.owner, connection.repo_name, auth.token)
      if (!metadata.ok) {
        await admin.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: metadata.code })
        continue
      }
      const owner = String(metadata.data?.owner?.login || connection.owner)
      const repoName = String(metadata.data?.name || connection.repo_name)
      if (connection.github_repo_id && Number(metadata.data?.id) !== Number(connection.github_repo_id)) {
        await admin.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: "not_found" })
        continue
      }
      const activity = await readRepositoryActivity(owner, repoName, auth.token)
      if (!activity.ok) {
        await admin.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: activity.code })
        continue
      }
      for (const commit of activity.commits || []) {
        const mapped = mapCommitActivity(owner, repoName, commit)
        if (!mapped?.activity_at) continue
        await admin.rpc("github_upsert_activity", {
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
        await admin.rpc("github_upsert_activity", {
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
      await admin.rpc("github_finish_project_sync", {
        p_project_id: projectId,
        p_owner: owner,
        p_repo_name: repoName,
        p_github_repo_id: connection.github_repo_id,
      })
      synchronized += 1
    } catch {
      await admin.rpc("github_fail_project_sync", { p_project_id: projectId, p_error_code: "sync_failed" })
    }
  }

  return json({ claimed: connections.length, synchronized })
})

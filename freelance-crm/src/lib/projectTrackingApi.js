import { supabase } from "./supabase.js"

export const PUBLIC_STATUSES = ["planning", "in_progress", "on_hold", "completed", "cancelled"]
export const PUBLIC_TITLE_MAX = 80
export const PUBLIC_MILESTONE_TITLE_MAX = 80
export const PUBLIC_UPDATE_BODY_MAX = 500
export const TRACKING_EXPIRY_DEFAULT = 90
export const TRACKING_EXPIRY_MAX = 365
export const TRACKING_EXPIRY_PRESETS = [7, 30, 90, 180, 365]

const STALE_MESSAGES = [
  "The public configuration has changed. Reload and try again.",
  "The sharing state has changed. Reload and try again.",
  "The tracking link has changed. Reload and try again.",
]

function firstRow(data) {
  if (Array.isArray(data)) return data[0] ?? null
  return data ?? null
}

function looksLikeNetwork(error) {
  const message = String(error?.message || error || "")
  return /failed to fetch|network|timeout|load failed/i.test(message) || error?.name === "TypeError"
}

function permissionFailure(error) {
  const message = String(error?.message || "")
  const code = String(error?.code || "")
  return code === "42501" || /administrator is required|permission denied|not authorized|JWT/i.test(message)
}

export function sanitizeTrackingMessage(value) {
  return String(value || "")
    .replace(/[A-Za-z0-9_-]{43}/g, "[redacted]")
    .replace(/\/track#[^\s]+/g, "/track#[redacted]")
}

export function classifyTrackingError(error, fallback = "The tracking request could not be completed.") {
  if (!error) {
    return { ok: false, kind: "unknown", stale: false, message: fallback }
  }
  if (looksLikeNetwork(error)) {
    return { ok: false, kind: "network", stale: false, message: "The tracking request could not reach the server." }
  }
  const raw = sanitizeTrackingMessage(error.message || fallback)
  if (permissionFailure(error)) {
    return { ok: false, kind: "permission", stale: false, message: "An active administrator is required." }
  }
  if (STALE_MESSAGES.some((item) => raw.includes(item))) {
    return { ok: false, kind: "stale", stale: true, message: raw }
  }
  if (/not valid|required|already exists|must be enabled|no tracking link/i.test(raw)) {
    return { ok: false, kind: "validation", stale: false, message: raw }
  }
  return { ok: false, kind: "unknown", stale: false, message: raw || fallback }
}

function unavailable() {
  return { ok: false, kind: "network", stale: false, message: "Supabase is not connected." }
}

async function rpc(name, args) {
  if (!supabase) return unavailable()
  try {
    const { data, error } = await supabase.rpc(name, args)
    if (error) return classifyTrackingError(error)
    return { ok: true, data }
  } catch (error) {
    return classifyTrackingError(error)
  }
}

export function validatePublicTitle(value, { required = false } = {}) {
  const title = String(value ?? "").trim()
  if (!title) return required ? "A public title is required." : ""
  if (title.length > PUBLIC_TITLE_MAX) return "The public title must be 80 characters or fewer."
  return ""
}

export function validatePublicStatus(value) {
  const status = String(value ?? "").trim()
  if (!status) return ""
  if (!PUBLIC_STATUSES.includes(status)) return "The public status is not valid."
  return ""
}

export function validateExpiryDays(value) {
  const days = Number(value)
  if (!Number.isInteger(days) || days < 1 || days > TRACKING_EXPIRY_MAX) {
    return "Expiration must be a whole number of days from 1 to 365."
  }
  return ""
}

export function validatePublicMilestoneTitle(value) {
  const title = String(value ?? "").trim()
  if (!title) return "A public milestone title is required."
  if (title.length > PUBLIC_MILESTONE_TITLE_MAX) return "The public milestone title must be 80 characters or fewer."
  return ""
}

export function validatePublicUpdateBody(value) {
  const body = String(value ?? "").trim()
  if (!body) return "A public update is required."
  if (body.length > PUBLIC_UPDATE_BODY_MAX) return "The public update must be 500 characters or fewer."
  return ""
}

export async function readProjectPublicProfile(projectId) {
  const result = await rpc("admin_read_project_public_profile", { target_project_id: Number(projectId) })
  if (!result.ok) return result
  const row = firstRow(result.data)
  if (!row) {
    return {
      ok: true,
      profile: {
        project_id: Number(projectId),
        sharing_enabled: false,
        public_title: null,
        public_status: null,
        show_progress: false,
        show_deadline: false,
        updated_at: null,
      },
    }
  }
  return {
    ok: true,
    profile: {
      project_id: row.project_id,
      sharing_enabled: Boolean(row.sharing_enabled),
      public_title: row.public_title ?? null,
      public_status: row.public_status ?? null,
      show_progress: Boolean(row.show_progress),
      show_deadline: Boolean(row.show_deadline),
      updated_at: row.updated_at ?? null,
    },
  }
}

export async function saveProjectPublicProfile(projectId, draft, expectedUpdatedAt) {
  return rpc("admin_save_project_public_profile", {
    target_project_id: Number(projectId),
    next_public_title: draft.publicTitle,
    next_public_status: draft.publicStatus || null,
    next_show_progress: Boolean(draft.showProgress),
    next_show_deadline: Boolean(draft.showDeadline),
    expected_updated_at: expectedUpdatedAt ?? null,
  })
}

export async function setProjectPublicSharing(projectId, nextSharingEnabled, expectedSharingEnabled) {
  return rpc("admin_set_project_public_sharing", {
    target_project_id: Number(projectId),
    next_sharing_enabled: Boolean(nextSharingEnabled),
    expected_sharing_enabled: expectedSharingEnabled,
  })
}

export async function readProjectPublicContent(projectId) {
  const result = await rpc("admin_read_project_public_content", { target_project_id: Number(projectId) })
  if (!result.ok) return result
  const rows = Array.isArray(result.data) ? result.data : []
  return {
    ok: true,
    milestones: rows.filter((row) => row.item_kind === "milestone"),
    updates: rows.filter((row) => row.item_kind === "update"),
  }
}

export async function publishProjectMilestone(projectId, milestoneId, publicTitle) {
  return rpc("admin_publish_project_milestone", {
    target_project_id: Number(projectId),
    target_milestone_id: milestoneId,
    next_public_title: publicTitle,
  })
}

export async function unpublishProjectMilestone(projectId, milestoneId) {
  return rpc("admin_unpublish_project_milestone", {
    target_project_id: Number(projectId),
    target_milestone_id: milestoneId,
  })
}

export async function publishProjectUpdate(projectId, updateId, publicBody) {
  return rpc("admin_publish_project_update", {
    target_project_id: Number(projectId),
    target_update_id: updateId,
    next_public_body: publicBody,
  })
}

export async function unpublishProjectUpdate(projectId, updateId) {
  return rpc("admin_unpublish_project_update", {
    target_project_id: Number(projectId),
    target_update_id: updateId,
  })
}

export async function readProjectTrackingLinkStatus(projectId) {
  const result = await rpc("admin_read_project_tracking_link_status", { target_project_id: Number(projectId) })
  if (!result.ok) return result
  const rows = Array.isArray(result.data) ? result.data : []
  return {
    ok: true,
    links: rows.map((row) => ({
      link_id: row.link_id,
      label: row.label ?? null,
      created_at: row.created_at ?? null,
      expires_at: row.expires_at ?? null,
      revoked_at: row.revoked_at ?? null,
      usable: Boolean(row.usable),
    })),
  }
}

function issuedLink(result) {
  if (!result.ok) return result
  const row = firstRow(result.data)
  if (!row?.tracking_token || !row?.link_id) {
    return { ok: false, kind: "unknown", stale: false, message: "The tracking link response was incomplete." }
  }
  return {
    ok: true,
    linkId: row.link_id,
    expiresAt: row.expires_at ?? null,
    trackingToken: row.tracking_token,
  }
}

export async function generateProjectTrackingLink(projectId, expiresInDays = TRACKING_EXPIRY_DEFAULT) {
  const expiryError = validateExpiryDays(expiresInDays)
  if (expiryError) return { ok: false, kind: "validation", stale: false, message: expiryError }
  return issuedLink(await rpc("admin_generate_project_tracking_link", {
    target_project_id: Number(projectId),
    expires_in_days: Number(expiresInDays),
    next_label: null,
  }))
}

export async function rotateProjectTrackingLink(projectId, expectedLinkId, expiresInDays = TRACKING_EXPIRY_DEFAULT) {
  const expiryError = validateExpiryDays(expiresInDays)
  if (expiryError) return { ok: false, kind: "validation", stale: false, message: expiryError }
  if (!expectedLinkId) {
    return { ok: false, kind: "stale", stale: true, message: "The tracking link has changed. Reload and try again." }
  }
  return issuedLink(await rpc("admin_rotate_project_tracking_link", {
    target_project_id: Number(projectId),
    expected_link_id: expectedLinkId,
    expires_in_days: Number(expiresInDays),
    next_label: null,
  }))
}

export async function revokeProjectTrackingLink(projectId, expectedLinkId) {
  if (!expectedLinkId) {
    return { ok: false, kind: "stale", stale: true, message: "The tracking link has changed. Reload and try again." }
  }
  return rpc("admin_revoke_project_tracking_link", {
    target_project_id: Number(projectId),
    expected_link_id: expectedLinkId,
  })
}

export async function previewProjectPublicTracking(projectId) {
  const result = await rpc("preview_project_public_tracking", { target_project_id: Number(projectId) })
  if (!result.ok) return result
  return { ok: true, projection: result.data ?? null }
}

import { supabase } from "./supabase.js"

export const READINESS_BATCH_LIMIT = 200

export function accountOriginLabel(origin) {
  if (origin === "public") return "Public registration"
  if (origin == null || origin === "") return "Administrator invitation"
  return "Origin unavailable"
}

export function originIsVerified(profile) {
  return Boolean(profile) && Object.prototype.hasOwnProperty.call(profile, "account_origin")
}

export function canResendInvite(profile) {
  if (!profile || profile.status !== "pending_approval") return false
  if (!originIsVerified(profile)) return false
  return profile.account_origin !== "public"
}

export function chunkAccountIds(userIds, size = READINESS_BATCH_LIMIT) {
  const unique = [...new Set((userIds || []).filter(Boolean))]
  const chunks = []
  for (let index = 0; index < unique.length; index += size) {
    chunks.push(unique.slice(index, index + size))
  }
  return chunks
}

export function readinessById(rows) {
  const map = {}
  for (const row of rows || []) {
    if (row?.user_id) map[row.user_id] = row
  }
  return map
}

export function approvalBlockReason(readinessState, userId) {
  if (!readinessState || readinessState.status === "loading") {
    return "Account readiness is still being checked."
  }
  if (readinessState.status !== "ready") {
    return "Account readiness could not be verified."
  }
  const row = readinessState.byId?.[userId]
  if (!row) return "Account readiness could not be verified."
  if (row.approval_eligible) return ""
  return row.ineligible_reason || "This account is not eligible for approval."
}

export async function fetchAccountReadiness(userIds) {
  if (!supabase) {
    return { status: "error", byId: {}, rows: [], message: "Supabase is not connected." }
  }
  const chunks = chunkAccountIds(userIds)
  if (chunks.length === 0) {
    return { status: "ready", byId: {}, rows: [], message: "" }
  }

  const rows = []
  for (const chunk of chunks) {
    const { data, error } = await supabase.rpc("admin_list_account_readiness", {
      p_user_ids: chunk,
    })
    if (error) {
      return {
        status: "error",
        byId: {},
        rows: [],
        message: readinessProblem(error),
      }
    }
    rows.push(...(data ?? []))
  }

  return { status: "ready", byId: readinessById(rows), rows, message: "" }
}

function readinessProblem(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/active administrator is required/i.test(text)) return "An active administrator is required."
  if (error?.code === "PGRST202" || /could not find the function/i.test(text)) {
    return "Account readiness is not installed yet. Run supabase/local/auth_phase11_admin_approval.sql, then reload."
  }
  if (error?.code === "42501") return "This account cannot review readiness."
  return "Account readiness could not be loaded."
}

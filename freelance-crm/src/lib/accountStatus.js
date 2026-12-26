import { supabase } from "./supabase.js"

export const ACCOUNT_STATUS_FILTERS = [
  ["all", "All"],
  ["pending_verification", "Pending verification"],
  ["pending_approval", "Pending approval"],
  ["active", "Active"],
  ["rejected", "Rejected"],
  ["inactive", "Inactive"],
]

const LABELS = {
  pending_verification: "Pending Verification",
  pending_approval: "Pending Approval",
  active: "Active",
  rejected: "Rejected",
  inactive: "Inactive",
}

const TRANSITIONS = {
  pending_verification: ["rejected"],
  pending_approval: ["active", "rejected"],
  active: ["inactive"],
  inactive: ["active"],
  rejected: ["pending_approval"],
}

export function accountStatusLabel(status) {
  return LABELS[status] || "Unknown"
}

export function isAllowedAccountTransition(fromStatus, toStatus) {
  return (TRANSITIONS[fromStatus] || []).includes(toStatus)
}

export function accountStatusActions(status) {
  if (status === "pending_verification") {
    return [action("rejected", "Reject", "Reject account", "The account stays closed.")]
  }
  if (status === "pending_approval") {
    return [
      action("active", "Approve", "Approve account", "The account can open its workspace after approval."),
      action("rejected", "Reject", "Reject account", "The account stays closed."),
    ]
  }
  if (status === "active") {
    return [action("inactive", "Deactivate", "Deactivate account", "The records stay stored, and the account cannot open the workspace.")]
  }
  if (status === "inactive") {
    return [action("active", "Reactivate", "Reactivate account", "The account can open its workspace again.")]
  }
  if (status === "rejected") {
    return [action("pending_approval", "Return to approval", "Return account to approval", "An administrator can approve it from the approval list.")]
  }
  return []
}

export function accountStatusNotice(fromStatus, toStatus, noun) {
  if (fromStatus === "active" && toStatus === "inactive") return `${noun} deactivated. Their records were kept.`
  if (fromStatus === "inactive" && toStatus === "active") return `${noun} reactivated.`
  if (fromStatus === "pending_approval" && toStatus === "active") return `${noun} approved.`
  if (toStatus === "rejected") return `${noun} rejected. The workspace stays closed.`
  if (toStatus === "pending_approval") return `${noun} returned to approval.`
  return "The account status was updated."
}

export function storedAccountStatus(currentStatus, formStatus) {
  if (currentStatus !== "active" && currentStatus !== "inactive") return null
  const next = formStatus === "inactive" ? "inactive" : "active"
  if (next !== currentStatus && !isAllowedAccountTransition(currentStatus, next)) return null
  return next
}

export function accountTransitionError(fromStatus, toStatus) {
  if (!isAllowedAccountTransition(fromStatus, toStatus)) return "That status change is not allowed."
  return ""
}

export function accountStatusError(error) {
  const text = String(error?.message || "")
  if (/own role or status/i.test(text)) return "You cannot change your own role or status."
  if (/last active administrator/i.test(text)) return "The last active administrator cannot be changed."
  if (/status change is not allowed/i.test(text)) return "That status change is not allowed."
  if (/role cannot change while/i.test(text)) return "The role cannot change while a client, employee, or employer record still belongs to this profile. Remove that record first."
  if (/account status has changed/i.test(text)) return "The account status has changed. Reload and try again."
  if (/password or verified Google credential/i.test(text)) return "A password or verified Google credential must be ready before this account can become active."
  if (/email verification and credential setup/i.test(text)) return "Public registration must finish email verification and credential setup before approval."
  if (/active administrator is required/i.test(text)) return "An active administrator is required."
  return ""
}

const HOLDS = {
  pending_verification: {
    title: "Email verification needed",
    subtitle: "Confirm the email on this account, then choose a password before an administrator can approve it.",
  },
  pending_approval: {
    title: "Waiting for approval",
    subtitle: "An administrator still needs to approve this account. The workspace stays closed until then.",
  },
  rejected: {
    title: "Account not approved",
    subtitle: "An administrator declined this account. It cannot open the workspace.",
  },
  inactive: {
    title: "Account inactive",
    subtitle: "An administrator deactivated this login. Projects, messages, and payments are still stored.",
  },
}

export function accountHold(status) {
  return HOLDS[status] || {
    title: "Account unavailable",
    subtitle: "This account cannot open the workspace.",
  }
}

const INVITED_ROLES = ["client", "developer", "employer"]

export function accountHoldForProfile(profile) {
  if (profile?.status === "pending_verification" && profile?.account_origin === "public" && INVITED_ROLES.includes(profile.role)) {
    return {
      title: "Password setup needed",
      subtitle: "The email is verified. Choose a password before this account can wait for administrator approval.",
      setupPath: `/signup/${profile.role}/password`,
    }
  }
  if (profile?.status === "pending_approval" && profile?.account_origin === "public") {
    return accountHold("pending_approval")
  }
  if (profile?.status === "pending_approval" && INVITED_ROLES.includes(profile.role)) {
    return {
      title: "Finish account setup",
      subtitle: "Choose a password from the invitation before the workspace can open.",
      setupPath: "/accept-invite",
    }
  }
  return accountHold(profile?.status)
}

export async function applyAccountStatus(userId, fromStatus, toStatus, reason) {
  const blocked = accountTransitionError(fromStatus, toStatus)
  if (blocked) return blocked
  if (!supabase) return "Supabase is not connected."
  const { data, error } = await supabase.rpc("admin_apply_account_status", {
    p_user_id: userId,
    p_expected_status: fromStatus,
    p_new_status: toStatus,
    p_reason: reason || null,
  })
  if (error) return accountStatusError(error) || "The status could not be changed."
  if (!data?.ok) {
    if (data?.code === "conflict") return "The account status has changed. Reload and try again."
    return data?.message || "The status could not be changed."
  }
  return ""
}

function action(status, label, title, subtitle) {
  return { status, label, title, subtitle }
}

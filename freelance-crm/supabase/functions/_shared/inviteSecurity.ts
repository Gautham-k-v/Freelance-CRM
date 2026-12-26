// Invitation security shared by the client, developer, and employer functions.
//
// auth.admin.generateLink creates the Auth user and returns the one-time link.
// It does not send mail. inviteUserByEmail sends mail before the profile exists,
// so these functions do not call it.
//
// The notification outbox cannot carry this link. The queue would store the
// one-time link. After the profile and satellite rows exist, one plain-text
// message is sent through the configured invitation delivery path.
//
// Production delivery uses Resend when resend_api_key is set.
// Local delivery uses Mailpit only when INVITE_DELIVERY=mailpit and every
// local URL check passes. Missing or invalid configuration fails closed.
// Mailpit is never selected from request parameters, and production never
// falls back to Mailpit.

const SETUP_PATH = "/accept-invite"
const RESEND_URL = "https://api.resend.com/emails"
const RESEND_TIMEOUT_MS = 10000
const MAILPIT_TIMEOUT_MS = 10000
const INVITE_LIMIT = 10
const INVITE_WINDOW_SECONDS = 3600
const LOCAL_API_HOSTS = new Set(["127.0.0.1", "localhost", "kong", "supabase_kong_freelance-crm-local"])
const LOCAL_FRONTEND_HOSTS = new Set(["127.0.0.1", "localhost"])
const LOCAL_MAILPIT_HOSTS = new Set([
  "127.0.0.1",
  "localhost",
  "host.docker.internal",
  "supabase_inbucket_freelance-crm-local",
  "inbucket",
  "mailpit",
])

export async function assertActiveAdmin(caller, userId, deniedMessage) {
  const { data, error } = await caller.from("profiles").select("role, status").eq("id", userId).maybeSingle()
  if (error || !data) return { ok: false, status: 403, error: "Your admin profile could not be verified." }
  if (data.role !== "admin" || data.status !== "active") return { ok: false, status: 403, error: deniedMessage }
  return { ok: true }
}

export function inviteSetupUrl() {
  const value = Deno.env.get("INVITE_SETUP_URL") ?? ""
  let url
  try {
    url = new URL(value)
  } catch {
    return ""
  }
  if (url.protocol !== "http:" && url.protocol !== "https:") return ""
  if (url.username || url.password || url.search || url.hash) return ""
  if (url.pathname !== SETUP_PATH) return ""
  if (!url.hostname || url.hostname.includes("*")) return ""
  if (localMailpitDeliveryRequested() && !LOCAL_FRONTEND_HOSTS.has(url.hostname)) return ""
  return `${url.origin}${SETUP_PATH}`
}

export async function authLoginExists(admin, email) {
  const { data, error } = await admin.rpc("auth_login_exists", { p_email: email })
  if (error) return { ok: false, exists: false, error: "Existing accounts could not be checked." }
  return { ok: true, exists: data === true, error: "" }
}

export async function claimInvitationEmail(admin, email, actorId) {
  const { data, error } = await admin.rpc("claim_invitation_email", { p_email: email, p_actor: actorId })
  if (error) return { ok: false, claimed: false, token: "", error: "Invitation ownership could not be reserved." }
  if (!data) return { ok: true, claimed: false, token: "", error: "A login with this email already exists." }
  return { ok: true, claimed: true, token: data, error: "" }
}

export async function bindInvitationOwner(admin, email, token, userId) {
  const { data, error } = await admin.rpc("bind_invitation_owner", { p_email: email, p_token: token, p_user: userId })
  if (error || data !== true) return false
  return true
}

export async function invitationOwnerMatches(admin, email, token, userId) {
  const { data, error } = await admin.rpc("invitation_owner_matches", { p_email: email, p_token: token, p_user: userId })
  return !error && data === true
}

export async function releaseInvitationEmail(admin, email, token) {
  if (!token) return
  const { error } = await admin.rpc("release_invitation_email", { p_email: email, p_token: token })
  if (error) console.error("invite claim release failed")
}

export async function createInvitedUser(admin, email, fullName, redirectTo) {
  const existing = await authLoginExists(admin, email)
  if (!existing.ok) return { ok: false, created: false, existing: false, userId: "", actionLink: "", error: existing.error }
  if (existing.exists) {
    return { ok: false, created: false, existing: true, userId: "", actionLink: "", error: { message: "already registered" } }
  }

  const startedAt = Date.now()
  const { data, error } = await admin.auth.admin.generateLink({
    type: "invite",
    email,
    options: {
      data: { full_name: fullName },
      redirectTo,
    },
  })
  if (error || !data?.user?.id) return { ok: false, created: false, existing: false, userId: "", actionLink: "", error }

  const createdAt = Date.parse(data.user.created_at || "")
  const invitedAt = Date.parse(data.user.invited_at || "")
  const created = Number.isFinite(createdAt) && createdAt >= startedAt - 15000
  const invitedNow = Number.isFinite(invitedAt) && invitedAt >= startedAt - 15000
  if (!created || !invitedNow) {
    return { ok: false, created: false, existing: true, userId: data.user.id, actionLink: "", error: { message: "already registered" } }
  }

  const actionLink = data.properties?.action_link || ""
  if (!actionLink) return { ok: false, created: true, existing: false, userId: data.user.id, actionLink: "", error }
  return { ok: true, created: true, existing: false, userId: data.user.id, actionLink, error: null }
}

export async function removeInvitedUser(admin, userId) {
  const { error } = await admin.auth.admin.deleteUser(userId)
  if (error) {
    console.error("invite cleanup failed")
    return false
  }
  return true
}

export async function existingAccountForEmail(caller, email) {
  const escaped = String(email || "").replace(/[\\%_]/g, (character) => `\\${character}`)
  const { data, error } = await caller.from("profiles").select("id, email").ilike("email", escaped)
  if (error) return { ok: false, exists: false, error: "Existing accounts could not be checked." }
  const matches = (data ?? []).filter((profile) => String(profile.email || "").trim().toLowerCase() === email)
  if (matches.length) return { ok: true, exists: true, error: "A login with this email already exists." }
  return { ok: true, exists: false, error: "" }
}

export async function ownedInviteCleanup(admin, invited, savedMessage) {
  if (!invited?.created || !invited?.userId || !invited?.claimToken || !invited?.email) {
    return { status: 409, error: "A login with this email already exists." }
  }
  const owned = await invitationOwnerMatches(admin, invited.email, invited.claimToken, invited.userId)
  if (!owned) {
    return { status: 409, error: "A login with this email already exists." }
  }
  return undoInvite(admin, invited.userId, savedMessage)
}

export async function resendPendingInvite(admin, caller, userId, expectedRole, deniedMessage) {
  const setupUrl = inviteSetupUrl()
  if (!setupUrl) return { status: 500, error: "Invitations are not configured on the server yet." }

  const profileRead = await caller
    .from("profiles")
    .select("id, email, full_name, role, status, account_origin")
    .eq("id", userId)
    .maybeSingle()
  if (profileRead.error || !profileRead.data) {
    return { status: 404, error: "That pending account could not be found." }
  }
  const profile = profileRead.data
  if (profile.role !== expectedRole) return { status: 403, error: deniedMessage }
  if (profile.account_origin === "public") {
    return { status: 409, error: "Public registrations cannot receive an invitation resend." }
  }
  if (profile.status !== "pending_approval") {
    return { status: 409, error: "Only a pending invitation can be resent." }
  }
  const email = String(profile.email || "").trim().toLowerCase()
  if (!email) return { status: 400, error: "That pending account has no email address." }

  const { data, error } = await admin.auth.admin.generateLink({
    type: "invite",
    email,
    options: {
      data: { full_name: profile.full_name || "" },
      redirectTo: setupUrl,
    },
  })
  if (error || !data?.user?.id) {
    return { status: 400, error: "The invitation could not be resent." }
  }
  if (data.user.id !== userId) {
    return { status: 409, error: "The invitation does not belong to that pending account." }
  }
  const actionLink = data.properties?.action_link || ""
  if (!actionLink) return { status: 400, error: "The invitation could not be resent." }

  const sent = await sendInviteEmail(email, actionLink, `invite-resend:${userId}:${Date.now()}`)
  if (sent.delivery === "sent") return { status: 200, ok: true, delivery: "sent" }
  if (sent.delivery === "uncertain") {
    return {
      status: 200,
      ok: false,
      delivery: "uncertain",
      error: "The invitation email was not confirmed. Check Mailpit before sending another invite.",
    }
  }
  return { status: 400, error: "The invitation email was rejected. The pending account was kept." }
}

export async function consumeInviteLimit(admin, actorId) {
  const { data, error } = await admin.rpc("consume_rate_limit", {
    p_bucket: "invitations",
    p_actor: actorId,
    p_limit: INVITE_LIMIT,
    p_window_seconds: INVITE_WINDOW_SECONDS,
  })
  if (error) return { ok: false, status: 503, error: "Invitation limits are not ready yet." }
  if (data !== true) return { ok: false, status: 429, error: "Too many invitations were sent. Try again later." }
  return { ok: true }
}

export async function sendInviteEmail(email, actionLink, idempotencyKey) {
  const emailFrom = Deno.env.get("email_from") ?? ""
  if (!emailFrom || !email || !actionLink || !idempotencyKey) {
    console.error("invite email", "not_configured")
    return { delivery: "rejected" }
  }

  const deliveryMode = (Deno.env.get("INVITE_DELIVERY") ?? "").trim().toLowerCase()
  if (deliveryMode === "mailpit") return sendInviteEmailThroughMailpit(email, actionLink, emailFrom)
  if (deliveryMode && deliveryMode !== "resend") {
    console.error("invite email", "not_configured")
    return { delivery: "rejected" }
  }
  return sendInviteEmailThroughResend(email, actionLink, emailFrom, idempotencyKey)
}

export function invitationSendResult(delivery) {
  if (delivery === "sent") return { removeUser: false, status: 200, body: { ok: true, delivery: "sent" } }
  if (delivery === "uncertain") {
    return {
      removeUser: false,
      status: 200,
      body: {
        ok: false,
        delivery: "uncertain",
        error: "The account was created, but the invitation email was not confirmed. Do not send another invite until you check whether it arrived.",
      },
    }
  }
  return {
    removeUser: true,
    status: 400,
    body: {
      ok: false,
      delivery: "rejected",
      error: "The invitation email was rejected, so the new login was removed.",
    },
  }
}

export function inviteFailure(error) {
  const message = String(error?.message || "")
  if (/already|registered|exists/i.test(message)) return "A login with this email already exists."
  return "The login invite could not be created."
}

export function safeErrorCode(error) {
  const code = String(error?.code || "").trim()
  return code || "no matching row was saved"
}

export async function undoInvite(admin, userId, savedMessage) {
  const removed = await removeInvitedUser(admin, userId)
  if (!removed) {
    return {
      status: 500,
      error: "The new login could not be removed. Do not retry until an administrator deletes that email.",
    }
  }
  return { status: 400, error: savedMessage }
}

function localMailpitDeliveryRequested() {
  return (Deno.env.get("INVITE_DELIVERY") ?? "").trim().toLowerCase() === "mailpit"
}

function localApiConfigured() {
  const value = Deno.env.get("SUPABASE_URL") ?? ""
  try {
    const url = new URL(value)
    return (url.protocol === "http:" || url.protocol === "https:") && LOCAL_API_HOSTS.has(url.hostname)
  } catch {
    return false
  }
}

function mailpitEndpoint() {
  const value = Deno.env.get("MAILPIT_URL") ?? ""
  let url
  try {
    url = new URL(value)
  } catch {
    return ""
  }
  if (url.protocol !== "http:") return ""
  if (url.username || url.password || url.search || url.hash) return ""
  if (url.pathname !== "/" && url.pathname !== "") return ""
  if (!LOCAL_MAILPIT_HOSTS.has(url.hostname)) return ""
  return url.origin
}

async function sendInviteEmailThroughMailpit(email, actionLink, emailFrom) {
  if (!localApiConfigured() || !inviteSetupUrl()) {
    console.error("invite email", "not_configured")
    return { delivery: "rejected" }
  }
  const mailpitUrl = mailpitEndpoint()
  if (!mailpitUrl) {
    console.error("invite email", "not_configured")
    return { delivery: "rejected" }
  }

  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), MAILPIT_TIMEOUT_MS)
  try {
    const response = await fetch(`${mailpitUrl}/api/v1/send`, {
      method: "POST",
      signal: controller.signal,
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        From: { Email: emailFrom, Name: "Freelance CRM" },
        To: [{ Email: email }],
        Subject: "Finish setting up your workspace",
        Text: `Choose a password to open your workspace:\n\n${actionLink}\n`,
      }),
    })
    await response.body?.cancel()
    if (response.ok) return { delivery: "sent" }
    if (response.status === 429 || response.status >= 500) {
      console.error("invite email", "uncertain", response.status)
      return { delivery: "uncertain" }
    }
    console.error("invite email", "rejected", response.status)
    return { delivery: "rejected" }
  } catch (error) {
    const name = error && typeof error === "object" && "name" in error ? error.name : ""
    console.error("invite email", name === "AbortError" ? "timeout" : "network")
    return { delivery: "uncertain" }
  } finally {
    clearTimeout(timer)
  }
}

async function sendInviteEmailThroughResend(email, actionLink, emailFrom, idempotencyKey) {
  const resendKey = Deno.env.get("resend_api_key") ?? ""
  if (!resendKey) {
    console.error("invite email", "not_configured")
    return { delivery: "rejected" }
  }
  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), RESEND_TIMEOUT_MS)
  try {
    const response = await fetch(RESEND_URL, {
      method: "POST",
      signal: controller.signal,
      headers: {
        Authorization: `Bearer ${resendKey}`,
        "Content-Type": "application/json",
        "Idempotency-Key": idempotencyKey,
      },
      body: JSON.stringify({
        from: emailFrom,
        to: [email],
        subject: "Finish setting up your workspace",
        text: `Choose a password to open your workspace:\n\n${actionLink}\n`,
      }),
    })
    await response.body?.cancel()
    if (response.ok) return { delivery: "sent" }
    if (response.status === 429 || response.status >= 500) {
      console.error("invite email", "uncertain", response.status)
      return { delivery: "uncertain" }
    }
    console.error("invite email", "rejected", response.status)
    return { delivery: "rejected" }
  } catch (error) {
    const name = error && typeof error === "object" && "name" in error ? error.name : ""
    console.error("invite email", name === "AbortError" ? "timeout" : "network")
    return { delivery: "uncertain" }
  } finally {
    clearTimeout(timer)
  }
}

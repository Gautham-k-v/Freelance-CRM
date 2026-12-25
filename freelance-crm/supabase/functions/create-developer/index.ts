import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { assertActiveAdmin, authLoginExists, bindInvitationOwner, claimInvitationEmail, consumeInviteLimit, createInvitedUser, existingAccountForEmail, invitationSendResult, inviteFailure, inviteSetupUrl, ownedInviteCleanup, releaseInvitationEmail, resendPendingInvite, safeErrorCode, sendInviteEmail } from "../_shared/inviteSecurity.ts"

Deno.serve((request) => withBrowserCors(request, () => handleDeveloperInvite(request)))

async function handleDeveloperInvite(request) {

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const token = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(token)
    if (userError || !userData.user) return json({ error: "Sign in as an admin before managing employees." }, 401)

    const adminCheck = await assertActiveAdmin(caller, userData.user.id, "Only an active admin can manage employee logins.")
    if (!adminCheck.ok) return json({ error: adminCheck.error }, adminCheck.status)
    if (!serviceKey) return json({ error: "Employee invites are not configured on the server yet." }, 500)

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })

    const body = await request.json()
    if (body.action === "update-email") return updateEmail(caller, admin, body)
    if (body.action === "resend") return resendDeveloperInvite(caller, admin, body, userData.user.id)
    return createDeveloperAccount(caller, admin, body, userData.user.id)
  } catch {
    return json({ error: "The employee request could not be completed." }, 500)
  }
}

async function createDeveloperAccount(caller, admin, body, actorId) {
  const email = clean(body.email).toLowerCase()
  const fullName = clean(body.fullName)
  if (!fullName || !email) return json({ error: "Name and email are required." }, 400)

  const setupUrl = inviteSetupUrl()
  if (!setupUrl) return json({ error: "Invitations are not configured on the server yet." }, 500)
  const existing = await existingAccountForEmail(caller, email)
  if (!existing.ok) return json({ error: existing.error }, 400)
  if (existing.exists) return json({ error: existing.error }, 409)

  const claim = await claimInvitationEmail(admin, email, actorId)
  if (!claim.ok) return json({ error: claim.error }, 503)
  if (!claim.claimed) return json({ error: claim.error }, 409)

  try {
    const existingAfterClaim = await existingAccountForEmail(caller, email)
    if (!existingAfterClaim.ok) return json({ error: existingAfterClaim.error }, 400)
    if (existingAfterClaim.exists) return json({ error: existingAfterClaim.error }, 409)
    const login = await authLoginExists(admin, email)
    if (!login.ok) return json({ error: login.error }, 400)
    if (login.exists) return json({ error: "A login with this email already exists." }, 409)

    const limit = await consumeInviteLimit(admin, actorId)
    if (!limit.ok) return json({ error: limit.error }, limit.status)

    const invited = await createInvitedUser(admin, email, fullName, setupUrl)
    invited.claimToken = claim.token
    invited.email = email
    if (invited.created && invited.userId) {
      invited.created = await bindInvitationOwner(admin, email, claim.token, invited.userId)
    }
    if (invited.ok && !invited.created) {
      invited.ok = false
      invited.existing = true
    }
    if (!invited.ok) {
      logDatabaseError("developer invite", invited.error)
      if (invited.created) {
        const removed = await ownedInviteCleanup(admin, invited, "The login invite could not be created, so the new login was removed.")
        return json({ error: removed.error }, removed.status)
      }
      if (invited.existing) return json({ error: "A login with this email already exists." }, 409)
      return json({ error: inviteFailure(invited.error) }, 400)
    }

    const userId = invited.userId
    const profileWrite = await caller
      .from("profiles")
      .update({
        full_name: fullName,
        email,
        phone: clean(body.phone) || null,
        avatar_url: clean(body.avatarUrl) || null,
        role: "developer",
        status: "pending_approval",
      })
      .eq("id", userId)
      .select("id, role")
    if (profileWrite.error || !profileWrite.data?.length) {
      logDatabaseError("developer profile update", profileWrite.error)
      const removed = await ownedInviteCleanup(admin, invited, "The profile could not be saved, so the new login was removed.")
      return json({ error: removed.error }, removed.status)
    }

    const employeeWrite = await caller.from("employees").insert({
      user_id: userId,
      employee_code: `EMP-${userId.slice(0, 8).toUpperCase()}`,
      designation: clean(body.designation) || null,
      department: clean(body.department) || null,
      employment_type: clean(body.employmentType) || null,
      skills: clean(body.skills) || null,
      experience: clean(body.experience) || null,
      date_joined: clean(body.dateJoined) || null,
      pay_rate: money(body.payRate),
      pay_type: clean(body.payType) || null,
      notes: clean(body.notes) || null,
    }).select("id")
    if (employeeWrite.error || !employeeWrite.data?.length) {
      logDatabaseError("employee row insert", employeeWrite.error)
      const removed = await ownedInviteCleanup(admin, invited, "The employee record could not be saved, so the new login was removed.")
      return json({ error: removed.error }, removed.status)
    }

    const sent = await sendInviteEmail(email, invited.actionLink, `invite:${userId}`)
    const delivery = invitationSendResult(sent.delivery)
    if (delivery.removeUser) {
      const removed = await ownedInviteCleanup(admin, invited, delivery.body.error)
      return json({ error: removed.error, delivery: "rejected" }, removed.status)
    }
    return json(delivery.body, delivery.status)
  } finally {
    await releaseInvitationEmail(admin, email, claim.token)
  }
}

async function updateEmail(caller, admin, body) {
  const userId = clean(body.userId)
  const email = clean(body.email).toLowerCase()
  if (!userId || !email) return json({ error: "An employee and email are required." }, 400)

  const { data: employee } = await caller.from("employees").select("id").eq("user_id", userId).maybeSingle()
  if (!employee) return json({ error: "That profile is not an employee." }, 404)

  const { error: authError } = await admin.auth.admin.updateUserById(userId, { email, email_confirm: true })
  if (authError) {
    logDatabaseError("developer email change", authError)
    return json({ error: "The login email could not be changed." }, 400)
  }

  const { error: profileError } = await caller.from("profiles").update({ email }).eq("id", userId)
  if (profileError) {
    logDatabaseError("developer profile email", profileError)
    return json({ error: "The login email changed, but the profile email did not. Try saving again." }, 400)
  }
  return json({ ok: true })
}

async function resendDeveloperInvite(caller, admin, body, actorId) {
  const userId = clean(body.userId)
  if (!userId) return json({ error: "An employee is required." }, 400)
  const { data: employee } = await caller.from("employees").select("id").eq("user_id", userId).maybeSingle()
  if (!employee) return json({ error: "That profile is not an employee." }, 404)
  const limit = await consumeInviteLimit(admin, actorId)
  if (!limit.ok) return json({ error: limit.error }, limit.status)
  const resent = await resendPendingInvite(admin, caller, userId, "developer", "That profile is not an employee.")
  if (resent.error && resent.status !== 200) return json({ error: resent.error }, resent.status)
  return json({ ok: resent.ok !== false, delivery: resent.delivery || "sent", error: resent.error || undefined }, resent.status)
}

function clean(value) {
  return String(value || "").trim()
}

function money(value) {
  const text = clean(value)
  if (!text) return null
  const number = Number(text)
  return Number.isFinite(number) ? number : null
}

function logDatabaseError(step, error) {
  console.error(step, safeErrorCode(error))
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  })
}

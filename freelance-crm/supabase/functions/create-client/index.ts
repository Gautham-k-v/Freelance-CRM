import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { assertActiveAdmin, authLoginExists, bindInvitationOwner, claimInvitationEmail, consumeInviteLimit, createInvitedUser, existingAccountForEmail, invitationSendResult, inviteFailure, inviteSetupUrl, ownedInviteCleanup, releaseInvitationEmail, resendPendingInvite, safeErrorCode, sendInviteEmail, undoInvite } from "../_shared/inviteSecurity.ts"

Deno.serve((request) => withBrowserCors(request, () => handleClientInvite(request)))

async function handleClientInvite(request) {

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
    if (userError || !userData.user) return json({ error: "Sign in as an admin before managing clients." }, 401)

    // Same profile read the Admin Dashboard uses. Do not judge the role with the service-role client.
    const adminCheck = await assertActiveAdmin(caller, userData.user.id, "Only an active admin can manage client logins.")
    if (!adminCheck.ok) return json({ error: adminCheck.error }, adminCheck.status)
    if (!serviceKey) return json({ error: "Client invites are not configured on the server yet." }, 500)

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })

    const body = await request.json()
    if (body.action === "update-email") return updateEmail(caller, admin, body)
    if (body.action === "convert") return convertLead(caller, admin, body, userData.user.id)
    if (body.action === "resend") return resendClientInvite(caller, admin, body, userData.user.id)
    return createClientAccount(caller, admin, body, userData.user.id)
  } catch {
    return json({ error: "The client request could not be completed." }, 500)
  }
}

async function createClientAccount(caller, admin, body, actorId) {
  const email = clean(body.email).toLowerCase()
  const fullName = clean(body.fullName)
  if (!fullName || !email) return json({ error: "Name and email are required." }, 400)

  const created = await provisionClient(caller, admin, {
    email,
    fullName,
    phone: clean(body.phone) || null,
    companyName: clean(body.companyName) || null,
    website: clean(body.website) || null,
    address: clean(body.address) || null,
    notes: clean(body.notes) || null,
  }, actorId)
  return json(created.body, created.status)
}

async function convertLead(caller, admin, body, actorId) {
  const leadId = Number(body.leadId)
  if (!Number.isInteger(leadId) || leadId <= 0) return json({ error: "That lead could not be found." }, 400)

  const leadRead = await caller
    .from("leads")
    .select("id, name, company_name, email, phone, client_user_id, converted_at")
    .eq("id", leadId)
    .maybeSingle()
  if (leadRead.error) {
    logDatabaseError("lead conversion read", leadRead.error)
    return json({ error: "The lead could not be read." }, 400)
  }
  if (!leadRead.data) return json({ error: "That lead could not be found." }, 404)
  if (leadRead.data.client_user_id || leadRead.data.converted_at) {
    return json({ error: "This lead is already linked to a client. No invitation was sent." }, 409)
  }

  const email = clean(leadRead.data.email).toLowerCase()
  if (!email) return json({ error: "Add an email to this lead before converting it." }, 400)

  const profiles = await caller
    .from("profiles")
    .select("id, role, email")
    .ilike("email", escapeIlike(email))
  if (profiles.error) {
    logDatabaseError("lead conversion profile lookup", profiles.error)
    return json({ error: "Existing accounts could not be checked. The lead was not converted." }, 400)
  }

  const matches = (profiles.data ?? []).filter((profile) => clean(profile.email).toLowerCase() === email)
  if (matches.some((profile) => profile.role !== "client")) {
    return json({ error: "This email belongs to an existing account that is not a client. The lead was not converted." }, 409)
  }

  if (matches.length === 0) {
    const fullName = clean(leadRead.data.name)
    if (!fullName) return json({ error: "Add a name to this lead before converting it." }, 400)
    const created = await provisionClient(caller, admin, {
      email,
      fullName,
      phone: clean(leadRead.data.phone) || null,
      companyName: clean(leadRead.data.company_name) || null,
      website: null,
      address: null,
      notes: null,
    }, actorId)
    if (!created.retained || !created.userId) return json(created.body, created.status)
    return finishConversion(caller, admin, leadId, created.userId, true, created.body.delivery === "uncertain")
  }

  const clientRows = await caller.from("clients").select("user_id").in("user_id", matches.map((profile) => profile.id))
  if (clientRows.error) {
    logDatabaseError("lead conversion client lookup", clientRows.error)
    return json({ error: "Existing accounts could not be checked. The lead was not converted." }, 400)
  }
  const clientIds = new Set((clientRows.data ?? []).map((row) => row.user_id))
  if (matches.some((profile) => !clientIds.has(profile.id))) {
    return json({ error: "This email has a client profile without a client record. Repair that account before converting the lead." }, 409)
  }
  if (matches.length !== 1) {
    return json({ error: "More than one client account uses this email. Repair the duplicate accounts before converting the lead." }, 409)
  }

  return finishConversion(caller, admin, leadId, matches[0].id, false, false)
}

async function finishConversion(caller, admin, leadId, userId, createdAccount, uncertain) {
  const linked = await linkLead(caller, leadId, userId)
  if (linked.ok) {
    if (uncertain) {
      return json({
        ok: false,
        delivery: "uncertain",
        linked: true,
        error: "The client account was created and the lead was linked, but the invitation email was not confirmed. Do not send another invite until you check whether it arrived.",
      }, 200)
    }
    return json({
      ok: true,
      delivery: createdAccount ? "sent" : "linked",
      linked: true,
      message: createdAccount
        ? "Invite sent. The lead is linked to the new client."
        : "Lead linked to the existing client. No invitation was sent.",
    }, 200)
  }

  if (linked.reason === "taken" && createdAccount) {
    const removed = await undoInvite(admin, userId, "This lead was already linked to another client, so the new login was removed.")
    return json({ error: removed.error }, removed.status)
  }
  if (createdAccount) {
    return json({
      error: "The client account exists, but the lead link did not save. Convert this lead again; another invitation will not be sent.",
    }, 409)
  }
  if (linked.reason === "taken") {
    return json({ error: "This lead was already linked to a client. No invitation was sent." }, 409)
  }
  return json({ error: "The lead could not be linked. No invitation was sent." }, 409)
}

async function linkLead(caller, leadId, userId) {
  const update = await caller
    .from("leads")
    .update({
      client_user_id: userId,
      converted_at: new Date().toISOString(),
    })
    .eq("id", leadId)
    .is("client_user_id", null)
    .is("converted_at", null)
    .select("id")
  if (update.error) {
    logDatabaseError("lead link", update.error)
    return { ok: false, reason: "error" }
  }
  if (update.data?.length) return { ok: true, reason: "" }

  const current = await caller.from("leads").select("client_user_id").eq("id", leadId).maybeSingle()
  if (current.error) {
    logDatabaseError("lead link reread", current.error)
    return { ok: false, reason: "error" }
  }
  if (current.data?.client_user_id === userId) return { ok: true, reason: "" }
  return { ok: false, reason: "taken" }
}

async function provisionClient(caller, admin, input, actorId) {
  const setupUrl = inviteSetupUrl()
  if (!setupUrl) return { status: 500, body: { error: "Invitations are not configured on the server yet." }, userId: "", retained: false }
  const existing = await existingAccountForEmail(caller, input.email)
  if (!existing.ok) return { status: 400, body: { error: existing.error }, userId: "", retained: false }
  if (existing.exists) return { status: 409, body: { error: existing.error }, userId: "", retained: false }

  const claim = await claimInvitationEmail(admin, input.email, actorId)
  if (!claim.ok) return { status: 503, body: { error: claim.error }, userId: "", retained: false }
  if (!claim.claimed) return { status: 409, body: { error: claim.error }, userId: "", retained: false }

  try {
    const existingAfterClaim = await existingAccountForEmail(caller, input.email)
    if (!existingAfterClaim.ok) return { status: 400, body: { error: existingAfterClaim.error }, userId: "", retained: false }
    if (existingAfterClaim.exists) return { status: 409, body: { error: existingAfterClaim.error }, userId: "", retained: false }
    const login = await authLoginExists(admin, input.email)
    if (!login.ok) return { status: 400, body: { error: login.error }, userId: "", retained: false }
    if (login.exists) return { status: 409, body: { error: "A login with this email already exists." }, userId: "", retained: false }

    const limit = await consumeInviteLimit(admin, actorId)
    if (!limit.ok) return { status: limit.status, body: { error: limit.error }, userId: "", retained: false }

    const invited = await createInvitedUser(admin, input.email, input.fullName, setupUrl)
    invited.claimToken = claim.token
    invited.email = input.email
    if (invited.created && invited.userId) {
      invited.created = await bindInvitationOwner(admin, input.email, claim.token, invited.userId)
    }
    if (invited.ok && !invited.created) {
      invited.ok = false
      invited.existing = true
    }
    if (!invited.ok) {
      logDatabaseError("client invite", invited.error)
      if (invited.created) {
        const removed = await ownedInviteCleanup(admin, invited, "The login invite could not be created, so the new login was removed.")
        return { status: removed.status, body: { error: removed.error }, userId: "", retained: false }
      }
      if (invited.existing) return { status: 409, body: { error: "A login with this email already exists." }, userId: "", retained: false }
      return { status: 400, body: { error: inviteFailure(invited.error) }, userId: "", retained: false }
    }

    const userId = invited.userId
    const profileWrite = await caller
      .from("profiles")
      .update({
        full_name: input.fullName,
        email: input.email,
        phone: input.phone,
        role: "client",
        status: "pending_approval",
      })
      .eq("id", userId)
      .select("id, role")
    if (profileWrite.error || !profileWrite.data?.length) {
      logDatabaseError("client profile update", profileWrite.error)
      const removed = await ownedInviteCleanup(admin, invited, "The profile could not be saved, so the new login was removed.")
      return { status: removed.status, body: { error: removed.error }, userId: "", retained: false }
    }

    const clientWrite = await caller.from("clients").insert({
      user_id: userId,
      company_name: input.companyName,
      website: input.website,
      address: input.address,
      notes: input.notes,
    }).select("id")
    if (clientWrite.error || !clientWrite.data?.length) {
      logDatabaseError("client row insert", clientWrite.error)
      const removed = await ownedInviteCleanup(admin, invited, "The client record could not be saved, so the new login was removed.")
      return { status: removed.status, body: { error: removed.error }, userId: "", retained: false }
    }

    const sent = await sendInviteEmail(input.email, invited.actionLink, `invite:${userId}`)
    const delivery = invitationSendResult(sent.delivery)
    if (delivery.removeUser) {
      const removed = await ownedInviteCleanup(admin, invited, delivery.body.error)
      return { status: removed.status, body: { error: removed.error, delivery: "rejected" }, userId: "", retained: false }
    }
    return { status: delivery.status, body: delivery.body, userId, retained: true }
  } finally {
    await releaseInvitationEmail(admin, input.email, claim.token)
  }
}

async function updateEmail(caller, admin, body) {
  const userId = clean(body.userId)
  const email = clean(body.email).toLowerCase()
  if (!userId || !email) return json({ error: "A client and email are required." }, 400)

  const { data: client } = await caller.from("clients").select("id").eq("user_id", userId).maybeSingle()
  if (!client) return json({ error: "That profile is not a client." }, 404)

  const { error: authError } = await admin.auth.admin.updateUserById(userId, { email, email_confirm: true })
  if (authError) {
    logDatabaseError("client email change", authError)
    return json({ error: "The login email could not be changed." }, 400)
  }

  const { error: profileError } = await caller.from("profiles").update({ email }).eq("id", userId)
  if (profileError) {
    logDatabaseError("client profile email", profileError)
    return json({ error: "The login email changed, but the profile email did not. Try saving again." }, 400)
  }
  return json({ ok: true })
}

async function resendClientInvite(caller, admin, body, actorId) {
  const userId = clean(body.userId)
  if (!userId) return json({ error: "A client is required." }, 400)
  const { data: client } = await caller.from("clients").select("id").eq("user_id", userId).maybeSingle()
  if (!client) return json({ error: "That profile is not a client." }, 404)
  const limit = await consumeInviteLimit(admin, actorId)
  if (!limit.ok) return json({ error: limit.error }, limit.status)
  const resent = await resendPendingInvite(admin, caller, userId, "client", "That profile is not a client.")
  if (resent.error && resent.status !== 200) return json({ error: resent.error }, resent.status)
  return json({ ok: resent.ok !== false, delivery: resent.delivery || "sent", error: resent.error || undefined }, resent.status)
}

function logDatabaseError(step, error) {
  console.error(step, safeErrorCode(error))
}

function clean(value) {
  return String(value || "").trim()
}

function escapeIlike(value) {
  return value.replace(/[\\%_]/g, (character) => `\\${character}`)
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  })
}

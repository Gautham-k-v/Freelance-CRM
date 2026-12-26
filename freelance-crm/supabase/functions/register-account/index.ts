import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"
import { exchangeGoogleAuthCode, verifyGoogleIdToken } from "../_shared/googleCredential.ts"
import { authLoginExists } from "../_shared/inviteSecurity.ts"
import { sendRegistrationOtpEmail } from "../_shared/registrationMail.ts"

const PUBLIC_ROLES = new Set(["developer", "employer"])
const EMAIL_PATTERN = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const RESEND_COOLDOWN_SECONDS = 30
const REGISTER_LIMIT = 5
const REGISTER_WINDOW = 3600
const OTP_SEND_LIMIT = 8
const OTP_SEND_WINDOW = 3600
const VERIFY_ATTEMPT_LIMIT = 5

async function abandonCreatedUser(admin, userId) {
  if (!userId) return
  await admin.rpc("cleanup_unfinished_registration_records", { p_user_id: userId })
  await admin.auth.admin.deleteUser(userId)
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  })
}

function clean(value) {
  return String(value ?? "").trim()
}

function normalizeEmail(value) {
  return clean(value).toLowerCase()
}

function maskEmail(email) {
  const [local, domain] = email.split("@")
  if (!local || !domain) return "your email"
  const visible = local.slice(0, 1)
  return `${visible}***@${domain}`
}

function bearerToken(request) {
  const header = request.headers.get("Authorization") || request.headers.get("authorization") || ""
  const match = header.match(/^Bearer\s+(.+)$/i)
  return match ? match[1].trim() : ""
}

async function actorKey(request, email) {
  const forwarded = request.headers.get("x-forwarded-for") || request.headers.get("cf-connecting-ip") || "local"
  const raw = `${forwarded.split(",")[0].trim()}|${email}`
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(raw))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

async function consumeLimit(admin, bucket, key, limit, windowSeconds) {
  const { data, error } = await admin.rpc("consume_registration_limit", {
    p_bucket: bucket,
    p_actor_key: key,
    p_limit: limit,
    p_window_seconds: windowSeconds,
  })
  if (error) return { ok: false, status: 503, error: "Registration limits are not ready yet." }
  if (data !== true) return { ok: false, status: 429, error: "Too many registration attempts. Try again later." }
  return { ok: true }
}

async function issueOtp(admin, email, role) {
  const { data, error } = await admin.auth.admin.generateLink({
    type: "signup",
    email,
  })
  const otp = data?.properties?.email_otp || data?.email_otp || ""
  if (error || !otp) return { ok: false }
  const sent = await sendRegistrationOtpEmail(email, otp, role === "employer" ? "employer" : "developer")
  return { ok: sent.delivery === "sent", delivery: sent.delivery }
}

async function loadState(admin, email) {
  const { data, error } = await admin.from("registration_otp_state").select("email, user_id, role, last_sent_at, send_count, verify_attempts, window_started_at").eq("email", email).maybeSingle()
  if (error) return { ok: false, state: null }
  return { ok: true, state: data }
}

function cooldownRemaining(lastSentAt) {
  if (!lastSentAt) return 0
  const elapsed = (Date.now() - Date.parse(lastSentAt)) / 1000
  return Math.max(0, Math.ceil(RESEND_COOLDOWN_SECONDS - elapsed))
}

function sessionPayload(session) {
  if (!session?.access_token || !session?.refresh_token) return null
  return {
    access_token: session.access_token,
    refresh_token: session.refresh_token,
  }
}

async function handleRegister(admin, request, body) {
  const role = clean(body.role)
  const fullName = clean(body.fullName)
  const email = normalizeEmail(body.email)
  if (!PUBLIC_ROLES.has(role)) return json({ error: "Public registration is available only for developer and employer accounts." }, 400)
  if (!fullName) return json({ error: "Name is required." }, 400)
  if (!email || !EMAIL_PATTERN.test(email)) return json({ error: "Enter a valid email address." }, 400)

  const key = await actorKey(request, email)
  const limited = await consumeLimit(admin, "register", key, REGISTER_LIMIT, REGISTER_WINDOW)
  if (!limited.ok) return json({ error: limited.error }, limited.status)

  const existing = await authLoginExists(admin, email)
  if (!existing.ok) return json({ error: existing.error }, 400)
  if (existing.exists) return json({ error: "A login with this email already exists." }, 409)

  // GoTrue generates an undisclosed temporary password when none is supplied.
  // The registrant chooses a password only after signup OTP verification.
  const created = await admin.auth.admin.createUser({
    email,
    email_confirm: false,
    user_metadata: { full_name: fullName },
    app_metadata: { crm_provisioned: "public_registration" },
  })
  const userId = created.data?.user?.id || ""
  if (created.error || !userId) {
    if (/already|registered|exists/i.test(created.error?.message || "")) {
      return json({ error: "A login with this email already exists." }, 409)
    }
    return json({ error: "The account could not be created." }, 400)
  }

  const profileWrite = await admin.from("profiles").update({
    full_name: fullName,
    email,
    role,
    status: "pending_verification",
    account_origin: "public",
  }).eq("id", userId).select("id")
  if (profileWrite.error || !profileWrite.data?.length) {
    await abandonCreatedUser(admin, userId)
    return json({ error: "The account profile could not be saved." }, 500)
  }

  const satellite = role === "developer"
    ? await admin.from("employees").insert({
      user_id: userId,
      employee_code: `EMP-${userId.slice(0, 8).toUpperCase()}`,
      designation: clean(body.designation) || null,
    }).select("id")
    : await admin.from("employers").insert({
      user_id: userId,
      company_name: clean(body.companyName) || null,
    }).select("id")
  if (satellite.error || !satellite.data?.length) {
    await abandonCreatedUser(admin, userId)
    return json({ error: "The account record could not be saved." }, 500)
  }

  const issued = await issueOtp(admin, email, role)
  await admin.from("registration_otp_state").upsert({
    email,
    user_id: userId,
    role,
    last_sent_at: new Date().toISOString(),
    send_count: 1,
    verify_attempts: 0,
    window_started_at: new Date().toISOString(),
  })

  if (!issued.ok) {
    return json({
      ok: false,
      needsVerification: true,
      emailMasked: maskEmail(email),
      cooldownSeconds: RESEND_COOLDOWN_SECONDS,
      error: "The account was created, but the verification email was not confirmed. Use resend after the cooldown.",
    }, 200)
  }

  return json({
    ok: true,
    needsVerification: true,
    emailMasked: maskEmail(email),
    cooldownSeconds: RESEND_COOLDOWN_SECONDS,
  })
}

async function handleResend(admin, request, body) {
  const email = normalizeEmail(body.email)
  if (!email || !EMAIL_PATTERN.test(email)) return json({ error: "Enter a valid email address." }, 400)

  const key = await actorKey(request, email)
  const limited = await consumeLimit(admin, "otp_resend", key, OTP_SEND_LIMIT, OTP_SEND_WINDOW)
  if (!limited.ok) return json({ error: limited.error }, limited.status)

  const loaded = await loadState(admin, email)
  if (!loaded.ok) return json({ error: "The verification email could not be sent." }, 500)
  if (!loaded.state) {
    return json({ ok: true, cooldownSeconds: RESEND_COOLDOWN_SECONDS })
  }

  const { data: profile } = await admin.from("profiles").select("id, role, status, account_origin").eq("id", loaded.state.user_id).maybeSingle()
  if (!profile || profile.account_origin !== "public" || profile.status !== "pending_verification") {
    return json({ ok: true, cooldownSeconds: RESEND_COOLDOWN_SECONDS })
  }

  const claimed = await admin.rpc("claim_registration_otp_send", { p_email: email })
  if (claimed.error) return json({ error: "The verification email could not be sent." }, 503)
  if (typeof claimed.data === "number" && claimed.data > 0) {
    return json({ error: "Wait before requesting another verification code.", cooldownSeconds: claimed.data }, 429)
  }
  if (claimed.data !== 0) return json({ ok: true, cooldownSeconds: RESEND_COOLDOWN_SECONDS })

  const issued = await issueOtp(admin, email, profile.role)
  if (!issued.ok) return json({ error: "The verification email could not be sent." }, 503)
  return json({ ok: true, cooldownSeconds: RESEND_COOLDOWN_SECONDS, emailMasked: maskEmail(email) })
}

async function handleVerify(admin, anon, body) {
  const email = normalizeEmail(body.email)
  const token = clean(body.token)
  if (!email || !EMAIL_PATTERN.test(email)) return json({ error: "Enter a valid email address." }, 400)
  if (!/^\d{6}$/.test(token)) return json({ error: "Enter the 6-digit verification code." }, 400)

  const loaded = await loadState(admin, email)
  if (!loaded.ok) return json({ error: "The verification code could not be checked." }, 500)
  if (loaded.state && loaded.state.verify_attempts >= VERIFY_ATTEMPT_LIMIT) {
    return json({ error: "Too many verification attempts. Request a new code after the cooldown." }, 429)
  }

  const verified = await anon.auth.verifyOtp({ email, token, type: "signup" })
  if (verified.error || !verified.data?.session || !verified.data?.user) {
    if (loaded.state) {
      await admin.from("registration_otp_state").update({
        verify_attempts: (loaded.state.verify_attempts || 0) + 1,
      }).eq("email", email)
    }
    return json({ error: "This verification code is invalid or has expired." }, 400)
  }

  const userClient = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${verified.data.session.access_token}` } },
  })
  const completed = await userClient.rpc("complete_public_email_verification")
  const { data: profile } = await admin.from("profiles").select("role, status, account_origin").eq("id", verified.data.user.id).maybeSingle()
  if (completed.error || profile?.account_origin !== "public" || profile?.status !== "pending_verification") {
    return json({ error: "The email was confirmed, but password setup is not ready yet." }, 500)
  }

  await admin.from("registration_otp_state").delete().eq("email", email)
  return json({
    ok: true,
    status: profile.status,
    role: profile.role || "",
    needsPasswordSetup: true,
    session: sessionPayload(verified.data.session),
  })
}

async function handleSetPassword(admin, request, body) {
  const password = String(body.password ?? "")
  const confirm = String(body.confirmPassword ?? "")
  const requestedUserId = clean(body.userId)
  if (password.length < 8) return json({ error: "Password must be at least 8 characters." }, 400)
  if (password !== confirm) return json({ error: "The passwords do not match." }, 400)

  const token = bearerToken(request)
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
  if (!token || token === anonKey) return json({ error: "Verify the email on this account before choosing a password." }, 401)

  const userClient = createClient(Deno.env.get("SUPABASE_URL") ?? "", anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  })
  const current = await userClient.auth.getUser(token)
  const userId = current.data?.user?.id || ""
  if (current.error || !userId) return json({ error: "Verify the email on this account before choosing a password." }, 401)
  if (requestedUserId && requestedUserId !== userId) {
    return json({ error: "Password setup is limited to the verified account." }, 403)
  }

  const { data: profile } = await admin.from("profiles").select("id, role, status, account_origin, email").eq("id", userId).maybeSingle()
  if (!profile || profile.account_origin !== "public" || !PUBLIC_ROLES.has(profile.role)) {
    return json({ error: "This account is not waiting for password setup." }, 403)
  }
  if (profile.status === "pending_approval") {
    return json({ ok: true, status: "pending_approval", role: profile.role, alreadyComplete: true })
  }
  if (profile.status !== "pending_verification") {
    return json({ error: "This account is not waiting for password setup." }, 403)
  }
  if (!current.data.user.email_confirmed_at) {
    return json({ error: "Verify the email on this account before choosing a password." }, 403)
  }

  // The function client has no persisted GoTrue session. Bind the password
  // write to the verified JWT user, then let GoTrue hash the password.
  const saved = await admin.auth.admin.updateUserById(userId, { password })
  if (saved.error) {
    if (/at least|weak|password/i.test(saved.error.message || "")) {
      return json({ error: "The password was not saved. Choose a password of at least 8 characters." }, 400)
    }
    return json({ error: "The password was not saved. Try again." }, 400)
  }

  const completed = await userClient.rpc("complete_public_password_setup")
  const { data: nextProfile } = await admin.from("profiles").select("role, status, account_origin, email").eq("id", userId).maybeSingle()
  if (completed.error && nextProfile?.status !== "pending_approval") {
    return json({ error: "The password was saved, but the account is not waiting for approval yet." }, 500)
  }

  const anon = createClient(Deno.env.get("SUPABASE_URL") ?? "", Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
    auth: { persistSession: false, autoRefreshToken: false },
  })
  const signedIn = await anon.auth.signInWithPassword({
    email: nextProfile?.email || profile.email,
    password,
  })

  return json({
    ok: true,
    status: nextProfile?.status || "pending_approval",
    role: nextProfile?.role || profile.role,
    session: sessionPayload(signedIn.data?.session),
  })
}

async function handleStatus(admin, body) {
  const email = normalizeEmail(body.email)
  if (!email || !EMAIL_PATTERN.test(email)) return json({ cooldownSeconds: 0 })
  const loaded = await loadState(admin, email)
  if (!loaded.ok || !loaded.state) return json({ cooldownSeconds: 0 })
  return json({ cooldownSeconds: cooldownRemaining(loaded.state.last_sent_at), emailMasked: maskEmail(email) })
}

function googleIdentity(user) {
  const identities = Array.isArray(user?.identities) ? user.identities : []
  return identities.find((identity) => identity?.provider === "google") || null
}

function googleEmailVerified(identity) {
  return identity?.identity_data?.email_verified === true
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

function newIntentSecret() {
  const bytes = crypto.getRandomValues(new Uint8Array(32))
  return [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

async function handleStartGoogleRegistration(admin, request, body) {
  const role = clean(body.role)
  if (!PUBLIC_ROLES.has(role)) {
    return json({ error: "Public Google registration is available only for developer and employer accounts." }, 400)
  }
  const key = await actorKey(request, `google-start|${role}`)
  const limited = await consumeLimit(admin, "google_register", key, REGISTER_LIMIT, REGISTER_WINDOW)
  if (!limited.ok) return json({ error: limited.error }, limited.status)

  const expiresAt = new Date(Date.now() + 15 * 60 * 1000).toISOString()
  const intentSecret = newIntentSecret()
  const secretHash = await sha256Hex(intentSecret)
  const created = await admin.from("google_registration_intents").insert({
    role,
    expires_at: expiresAt,
    secret_hash: secretHash,
  }).select("id, role, expires_at").maybeSingle()
  if (created.error || !created.data?.id) {
    return json({ error: "Google registration could not be started." }, 500)
  }
  return json({
    ok: true,
    intentId: created.data.id,
    intentSecret,
    role: created.data.role,
    expiresAt: created.data.expires_at,
  })
}

function lifecycleRefusal(profile) {
  if (profile.status === "rejected") {
    return json({ error: "This account was rejected and cannot be reopened through Google registration." }, 403)
  }
  if (profile.status === "inactive") {
    return json({ error: "This account is inactive and cannot be reopened through Google registration." }, 403)
  }
  return null
}

async function findAuthUserIdByEmail(admin, email) {
  const listed = await admin.rpc("auth_login_exists", { p_email: email })
  if (listed.error || listed.data !== true) return ""
  const { data } = await admin.from("profiles").select("id, email").eq("email", email).maybeSingle()
  if (!data?.id || String(data.email || "").trim().toLowerCase() !== email) return ""
  return data.id
}

async function handleProvisionGoogleRegistration(admin, request, body) {
  const intentId = clean(body.intentId)
  const intentSecret = clean(body.intentSecret)
  const requestedRole = clean(body.role)
  const idToken = clean(body.idToken)
  const authCode = clean(body.authCode)
  const nonce = clean(body.nonce)
  if (!PUBLIC_ROLES.has(requestedRole)) {
    return json({ error: "Public Google registration is available only for developer and employer accounts." }, 400)
  }
  if (!intentId || !intentSecret) return json({ error: "Google registration is missing its trusted start request." }, 400)
  if (!idToken && !authCode) return json({ error: "Google registration needs a verified Google credential." }, 400)
  if (idToken && !nonce) return json({ error: "Google registration needs a verified Google credential." }, 400)

  const key = await actorKey(request, `google-provision|${requestedRole}`)
  const limited = await consumeLimit(admin, "google_register", key, REGISTER_LIMIT, REGISTER_WINDOW)
  if (!limited.ok) return json({ error: limited.error }, limited.status)

  const intentRead = await admin.from("google_registration_intents").select("id, role, expires_at, consumed_at, consumed_by, secret_hash").eq("id", intentId).maybeSingle()
  const intent = intentRead.data
  if (intentRead.error || !intent) return json({ error: "Google registration is missing its trusted start request." }, 400)
  if (intent.role !== requestedRole) {
    return json({ error: "Public Google registration is available only for developer and employer accounts." }, 400)
  }

  const secretHash = await sha256Hex(intentSecret)
  if (intent.secret_hash !== secretHash) {
    return json({ error: "Google registration is missing its trusted start request." }, 400)
  }
  if (intent.expires_at && Date.parse(intent.expires_at) <= Date.now() && !intent.consumed_at) {
    return json({ error: "That Google registration request has expired. Start again." }, 400)
  }

  const verified = authCode
    ? await exchangeGoogleAuthCode(authCode)
    : await verifyGoogleIdToken(idToken, nonce)
  if (!verified.ok) return json({ error: "Google registration needs a verified Google email." }, 403)

  let userId = await findAuthUserIdByEmail(admin, verified.email)
  let createdNow = false
  if (!userId) {
    const created = await admin.auth.admin.createUser({
      email: verified.email,
      email_confirm: true,
      user_metadata: { full_name: verified.fullName || verified.email.split("@")[0] },
      app_metadata: { crm_provisioned: "google_registration", provider: "google", providers: ["google"] },
    })
    userId = created.data?.user?.id || ""
    createdNow = Boolean(userId)
    if (created.error || !userId) {
      return json({ error: "Google registration could not create the account." }, 500)
    }
  }

  async function abandonGoogleCreatedUser() {
    if (createdNow && userId) await abandonCreatedUser(admin, userId)
  }

  const { data: profile } = await admin.from("profiles").select("id, role, status, account_origin, email, full_name").eq("id", userId).maybeSingle()
  if (!profile) {
    await abandonGoogleCreatedUser()
    return json({ error: "The account profile could not be loaded." }, 500)
  }
  if (profile.role === "admin" || profile.role === "client" || profile.account_origin === "invite") {
    await abandonGoogleCreatedUser()
    return json({ error: "This account cannot be claimed through public Google registration." }, 403)
  }
  if (profile.role && profile.role !== intent.role) {
    await abandonGoogleCreatedUser()
    return json({ error: "This Google identity already belongs to a different account role." }, 409)
  }
  const blocked = lifecycleRefusal(profile)
  if (blocked) {
    await abandonGoogleCreatedUser()
    return blocked
  }

  const consumed = await admin.rpc("consume_google_registration_intent", {
    p_id: intentId,
    p_secret_hash: secretHash,
    p_role: intent.role,
    p_user: userId,
  })
  if (consumed.error) {
    await abandonGoogleCreatedUser()
    return json({ error: "Google registration could not be completed." }, 500)
  }
  if (consumed.data === "proof" || consumed.data === "missing") {
    await abandonGoogleCreatedUser()
    return json({ error: "Google registration is missing its trusted start request." }, 400)
  }
  if (consumed.data === "role") {
    await abandonGoogleCreatedUser()
    return json({ error: "Public Google registration is available only for developer and employer accounts." }, 400)
  }
  if (consumed.data === "expired") {
    await abandonGoogleCreatedUser()
    return json({ error: "That Google registration request has expired. Start again." }, 400)
  }
  if (consumed.data === "consumed") {
    await abandonGoogleCreatedUser()
    return json({ error: "That Google registration request was already used." }, 409)
  }
  if (consumed.data !== "ok" && consumed.data !== "replay_same_user") {
    await abandonGoogleCreatedUser()
    return json({ error: "Google registration could not be completed." }, 400)
  }

  return json({ ok: true, idToken: verified.idToken })
}

async function handleCompleteGoogleRegistration(admin, request, body) {
  const intentId = clean(body.intentId)
  const intentSecret = clean(body.intentSecret)
  const requestedRole = clean(body.role)
  const token = bearerToken(request)
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
  if (!token || token === anonKey) return json({ error: "Sign in with Google before finishing registration." }, 401)
  if (!intentId || !intentSecret) return json({ error: "Google registration is missing its trusted start request." }, 400)

  const userClient = createClient(Deno.env.get("SUPABASE_URL") ?? "", anonKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: `Bearer ${token}` } },
  })
  const current = await userClient.auth.getUser(token)
  const user = current.data?.user
  const userId = user?.id || ""
  if (current.error || !userId) return json({ error: "Sign in with Google before finishing registration." }, 401)

  const loadedUser = await admin.auth.admin.getUserById(userId)
  const identity = googleIdentity(loadedUser.data?.user) || googleIdentity(user)
  if (loadedUser.error || !identity || !googleEmailVerified(identity)) {
    return json({ error: "Google registration needs a verified Google email." }, 403)
  }

  const intentRead = await admin.from("google_registration_intents").select("id, role, expires_at, consumed_at, consumed_by, secret_hash").eq("id", intentId).maybeSingle()
  const intent = intentRead.data
  if (intentRead.error || !intent) return json({ error: "Google registration is missing its trusted start request." }, 400)
  if (!PUBLIC_ROLES.has(intent.role) || (requestedRole && requestedRole !== intent.role)) {
    return json({ error: "Public Google registration is available only for developer and employer accounts." }, 400)
  }

  const email = normalizeEmail(user.email)
  const { data: profile } = await admin.from("profiles").select("id, role, status, account_origin, email, full_name").eq("id", userId).maybeSingle()
  if (!profile) return json({ error: "The account profile could not be loaded." }, 500)

  if (profile.role === "admin" || profile.role === "client" || profile.account_origin === "invite") {
    return json({ error: "This account cannot be claimed through public Google registration." }, 403)
  }
  if (profile.role && profile.role !== intent.role) {
    return json({ error: "This Google identity already belongs to a different account role." }, 409)
  }
  const blocked = lifecycleRefusal(profile)
  if (blocked) return blocked
  if (profile.role && profile.account_origin !== "public") {
    return json({ error: "This account cannot be claimed through public Google registration." }, 403)
  }

  const secretHash = await sha256Hex(intentSecret)
  const consumed = await admin.rpc("consume_google_registration_intent", {
    p_id: intentId,
    p_secret_hash: secretHash,
    p_role: intent.role,
    p_user: userId,
  })
  if (consumed.error) return json({ error: "Google registration could not be completed." }, 500)
  if (consumed.data === "proof" || consumed.data === "missing") {
    return json({ error: "Google registration is missing its trusted start request." }, 400)
  }
  if (consumed.data === "role") {
    return json({ error: "Public Google registration is available only for developer and employer accounts." }, 400)
  }
  if (consumed.data === "expired") {
    return json({ error: "That Google registration request has expired. Start again." }, 400)
  }
  if (consumed.data === "consumed") {
    return json({ error: "That Google registration request was already used." }, 409)
  }
  if (consumed.data !== "ok" && consumed.data !== "replay_same_user") {
    return json({ error: "Google registration could not be completed." }, 400)
  }

  const latestRead = await admin.from("profiles").select("id, role, status, account_origin, email, full_name").eq("id", userId).maybeSingle()
  const latest = latestRead.data
  if (!latest) return json({ error: "The account profile could not be loaded." }, 500)
  const latestBlocked = lifecycleRefusal(latest)
  if (latestBlocked) return latestBlocked
  if (latest.role === "admin" || latest.role === "client" || latest.account_origin === "invite") {
    return json({ error: "This account cannot be claimed through public Google registration." }, 403)
  }
  if (latest.role && latest.role !== intent.role) {
    return json({ error: "This Google identity already belongs to a different account role." }, 409)
  }
  if (latest.account_origin === "public" && latest.role === intent.role && latest.status === "pending_verification") {
    return json({ error: "This email already has a password registration in progress." }, 409)
  }
  if (latest.account_origin === "public" && latest.role === intent.role && (latest.status === "pending_approval" || latest.status === "active")) {
    return json({ ok: true, role: latest.role, status: latest.status, alreadyComplete: true })
  }
  if (latest.status === "active") {
    return json({ error: "This account is already active and cannot be changed through Google registration." }, 403)
  }

  const fullName = clean(body.fullName) || clean(user.user_metadata?.full_name) || clean(user.user_metadata?.name) || email.split("@")[0]
  const profileWrite = await admin.from("profiles").update({
    full_name: fullName,
    email,
    role: intent.role,
    status: "pending_approval",
    account_origin: "public",
  }).eq("id", userId).is("role", null).in("status", ["pending_approval", "pending_verification"]).select("id, role, status, account_origin")
  const assigned = profileWrite.data?.[0]
  if (profileWrite.error) {
    return json({ error: "The account profile could not be saved." }, 500)
  }
  if (!assigned) {
    const raced = await admin.from("profiles").select("role, status, account_origin").eq("id", userId).maybeSingle()
    const racedProfile = raced.data
    if (racedProfile) {
      const racedBlocked = lifecycleRefusal(racedProfile)
      if (racedBlocked) return racedBlocked
      if (racedProfile.account_origin === "public" && racedProfile.role === intent.role && (racedProfile.status === "pending_approval" || racedProfile.status === "active")) {
        return json({ ok: true, role: racedProfile.role, status: racedProfile.status, alreadyComplete: true })
      }
    }
    return json({ error: "This account cannot be claimed through public Google registration." }, 409)
  }

  if (intent.role === "developer") {
    const existing = await admin.from("employees").select("id").eq("user_id", userId).maybeSingle()
    if (!existing.data) {
      const satellite = await admin.from("employees").insert({
        user_id: userId,
        employee_code: `EMP-${userId.slice(0, 8).toUpperCase()}`,
        designation: clean(body.designation) || null,
      }).select("id")
      if (satellite.error || !satellite.data?.length) {
        return json({ error: "The account record could not be saved." }, 500)
      }
    }
  } else {
    const existing = await admin.from("employers").select("id").eq("user_id", userId).maybeSingle()
    if (!existing.data) {
      const satellite = await admin.from("employers").insert({
        user_id: userId,
        company_name: clean(body.companyName) || null,
      }).select("id")
      if (satellite.error || !satellite.data?.length) {
        return json({ error: "The account record could not be saved." }, 500)
      }
    }
  }

  const ready = await admin.rpc("record_google_registration_ready", { target: userId })
  if (ready.error) {
    return json({ error: "Google credential readiness could not be recorded." }, 500)
  }

  return json({ ok: true, role: intent.role, status: "pending_approval" })
}

Deno.serve((request) => withBrowserCors(request, async () => {
  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    if (!supabaseUrl || !anonKey || !serviceKey) return json({ error: "Registration is not configured on the server yet." }, 500)

    const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } })
    const anon = createClient(supabaseUrl, anonKey, { auth: { persistSession: false, autoRefreshToken: false } })
    const body = await request.json()
    const action = clean(body.action) || "register"
    if (action === "register") return handleRegister(admin, request, body)
    if (action === "resend") return handleResend(admin, request, body)
    if (action === "verify") return handleVerify(admin, anon, body)
    if (action === "set_password") return handleSetPassword(admin, request, body)
    if (action === "status") return handleStatus(admin, body)
    if (action === "start_google_registration") return handleStartGoogleRegistration(admin, request, body)
    if (action === "provision_google_registration") return handleProvisionGoogleRegistration(admin, request, body)
    if (action === "complete_google_registration") return handleCompleteGoogleRegistration(admin, request, body)
    return json({ error: "That registration action is not supported." }, 400)
  } catch {
    return json({ error: "The registration request could not be completed." }, 500)
  }
}))

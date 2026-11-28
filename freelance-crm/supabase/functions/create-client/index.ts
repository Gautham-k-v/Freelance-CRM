import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders })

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
    const { data: adminProfile, error: profileError } = await caller
      .from("profiles")
      .select("role")
      .eq("id", userData.user.id)
      .maybeSingle()
    if (profileError || !adminProfile) return json({ error: "Your admin profile could not be verified." }, 403)
    if (adminProfile.role !== "admin") return json({ error: "Only an admin can manage client logins." }, 403)
    if (!serviceKey) return json({ error: "Client invites are not configured on the server yet." }, 500)

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })

    const body = await request.json()
    if (body.action === "update-email") return updateEmail(caller, admin, body)
    return createClientAccount(caller, admin, body)
  } catch {
    return json({ error: "The client request could not be completed." }, 500)
  }
})

async function createClientAccount(caller, admin, body) {
  const email = clean(body.email).toLowerCase()
  const fullName = clean(body.fullName)
  if (!fullName || !email) return json({ error: "Name and email are required." }, 400)

  const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
    data: { full_name: fullName },
    redirectTo: safeRedirect(body.redirectTo),
  })
  if (inviteError || !invited.user) {
    logDatabaseError("client invite", inviteError)
    const message = /already|registered|exists/i.test(inviteError?.message || "")
      ? "A login with this email already exists."
      : cleanupMessage("The login invite could not be sent. Check that Supabase email is configured.", inviteError)
    return json({ error: message }, 400)
  }

  const userId = invited.user.id
  const profileWrite = await caller
    .from("profiles")
    .update({
      full_name: fullName,
      email,
      phone: clean(body.phone) || null,
      role: "client",
      status: "active",
    })
    .eq("id", userId)
    .select("id, role")
  if (profileWrite.error || !profileWrite.data?.length) {
    logDatabaseError("client profile update", profileWrite.error)
    await admin.auth.admin.deleteUser(userId)
    return json({ error: cleanupMessage("The profile could not be saved, so the new login was removed.", profileWrite.error) }, 400)
  }

  const clientWrite = await caller.from("clients").insert({
    user_id: userId,
    company_name: clean(body.companyName) || null,
    website: clean(body.website) || null,
    address: clean(body.address) || null,
    notes: clean(body.notes) || null,
  }).select("id")
  if (clientWrite.error || !clientWrite.data?.length) {
    logDatabaseError("client row insert", clientWrite.error)
    await admin.auth.admin.deleteUser(userId)
    return json({ error: cleanupMessage("The client record could not be saved, so the new login was removed.", clientWrite.error) }, 400)
  }

  return json({ ok: true })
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
    return json({ error: cleanupMessage("The login email changed, but the profile email did not. Try saving again.", profileError) }, 400)
  }
  return json({ ok: true })
}

function logDatabaseError(step, error) {
  if (!error) {
    console.error(step, "no matching row was saved")
    return
  }
  console.error(step, error.code || "", error.message || "", error.details || "", error.hint || "")
}

function cleanupMessage(fallback, error) {
  const detail = String(error?.message || "").replace(/https?:\/\/\S+/gi, "").trim()
  return detail ? `${fallback} ${detail}` : fallback
}

function clean(value) {
  return String(value || "").trim()
}

function safeRedirect(value) {
  if (typeof value !== "string" || !/^https?:\/\//.test(value)) return undefined
  return value
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  })
}

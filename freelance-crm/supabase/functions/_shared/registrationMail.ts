// Local registration OTP delivery. Mailpit only. Production never falls back here.
// The OTP is written to the local mailbox and is never returned to the caller.

const MAILPIT_TIMEOUT_MS = 10000
const LOCAL_API_HOSTS = new Set(["127.0.0.1", "localhost", "kong", "supabase_kong_freelance-crm-local"])
const LOCAL_MAILPIT_HOSTS = new Set([
  "127.0.0.1",
  "localhost",
  "host.docker.internal",
  "supabase_inbucket_freelance-crm-local",
  "inbucket",
  "mailpit",
])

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
  try {
    const url = new URL(value)
    if (url.protocol !== "http:" && url.protocol !== "https:") return ""
    if (url.username || url.password || url.search || url.hash) return ""
    if (!LOCAL_MAILPIT_HOSTS.has(url.hostname)) return ""
    return url.origin
  } catch {
    return ""
  }
}

export async function sendRegistrationOtpEmail(email, otp, roleLabel) {
  const emailFrom = Deno.env.get("email_from") ?? ""
  if (!emailFrom || !email || !otp || !roleLabel) return { delivery: "rejected" }
  if (!localMailpitDeliveryRequested() || !localApiConfigured()) return { delivery: "rejected" }
  const endpoint = mailpitEndpoint()
  if (!endpoint) return { delivery: "rejected" }

  const controller = new AbortController()
  const timer = setTimeout(() => controller.abort(), MAILPIT_TIMEOUT_MS)
  try {
    const response = await fetch(`${endpoint}/api/v1/send`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      signal: controller.signal,
      body: JSON.stringify({
        From: { Email: emailFrom, Name: "Freelance CRM" },
        To: [{ Email: email }],
        Subject: "Your Freelance CRM verification code",
        Text: `Use this verification code to confirm the email on your ${roleLabel} registration: ${otp}\n\nThe code expires in 60 minutes. If you did not request this, you can ignore this email.`,
      }),
    })
    if (!response.ok) return { delivery: "rejected" }
    return { delivery: "sent" }
  } catch {
    return { delivery: "uncertain" }
  } finally {
    clearTimeout(timer)
  }
}

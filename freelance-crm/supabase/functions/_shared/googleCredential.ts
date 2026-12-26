const GOOGLE_ISSUERS = new Set(["https://accounts.google.com", "accounts.google.com"])
const GOOGLE_CERTS_URL = "https://www.googleapis.com/oauth2/v3/certs"
const GOOGLE_TOKEN_URL = "https://oauth2.googleapis.com/token"

function decodeBase64Url(value) {
  const normalized = value.replace(/-/g, "+").replace(/_/g, "/")
  const padded = normalized + "=".repeat((4 - (normalized.length % 4)) % 4)
  const binary = atob(padded)
  const bytes = new Uint8Array(binary.length)
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i)
  return bytes
}

function decodeJson(value) {
  return JSON.parse(new TextDecoder().decode(decodeBase64Url(value)))
}

async function sha256Hex(value) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
}

async function googleKeys() {
  const response = await fetch(GOOGLE_CERTS_URL)
  if (!response.ok) return []
  const body = await response.json()
  return Array.isArray(body?.keys) ? body.keys : []
}

export async function verifyGoogleIdToken(idToken, expectedNonce = "") {
  const clientId = (Deno.env.get("GOOGLE_CLIENT_ID") ?? "").trim()
  if (!clientId || !idToken) return { ok: false }
  const parts = String(idToken).split(".")
  if (parts.length !== 3) return { ok: false }

  let header
  let payload
  try {
    header = decodeJson(parts[0])
    payload = decodeJson(parts[1])
  } catch {
    return { ok: false }
  }
  if (header?.alg !== "RS256" || !header?.kid) return { ok: false }

  const keys = await googleKeys()
  const jwk = keys.find((key) => key?.kid === header.kid && key?.kty === "RSA")
  if (!jwk) return { ok: false }

  const cryptoKey = await crypto.subtle.importKey(
    "jwk",
    jwk,
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["verify"],
  )
  const valid = await crypto.subtle.verify(
    "RSASSA-PKCS1-v1_5",
    cryptoKey,
    decodeBase64Url(parts[2]),
    new TextEncoder().encode(`${parts[0]}.${parts[1]}`),
  )
  if (!valid) return { ok: false }

  const now = Math.floor(Date.now() / 1000)
  if (!GOOGLE_ISSUERS.has(payload?.iss)) return { ok: false }
  if (payload?.aud !== clientId) return { ok: false }
  if (!payload?.exp || payload.exp < now) return { ok: false }
  if (payload?.email_verified !== true) return { ok: false }
  const email = String(payload?.email || "").trim().toLowerCase()
  const subject = String(payload?.sub || "").trim()
  if (!email || !subject) return { ok: false }

  if (expectedNonce) {
    const hashed = await sha256Hex(expectedNonce)
    if (payload?.nonce !== expectedNonce && payload?.nonce !== hashed) return { ok: false }
  } else if (payload?.nonce) {
    return { ok: false }
  }

  return {
    ok: true,
    email,
    subject,
    fullName: String(payload?.name || payload?.given_name || "").trim(),
    idToken,
  }
}

export async function exchangeGoogleAuthCode(code) {
  const clientId = (Deno.env.get("GOOGLE_CLIENT_ID") ?? "").trim()
  const clientSecret = (Deno.env.get("GOOGLE_CLIENT_SECRET") ?? "").trim()
  if (!clientId || !clientSecret || !code) return { ok: false }
  const body = new URLSearchParams({
    client_id: clientId,
    client_secret: clientSecret,
    code,
    grant_type: "authorization_code",
    redirect_uri: "postmessage",
  })
  const response = await fetch(GOOGLE_TOKEN_URL, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body,
  })
  if (!response.ok) return { ok: false }
  const payload = await response.json()
  if (!payload?.id_token) return { ok: false }
  return verifyGoogleIdToken(payload.id_token)
}

import { supabase } from "./supabase.js"
import { isLoginRole } from "./roles.js"
import { isPublicSignupRole } from "./registerApi.js"

const GOOGLE_ROLE_KEY = "crm-google-role"
const GOOGLE_INTENT_KEY = "crm-google-intent"
const GOOGLE_INTENT_SECRET_KEY = "crm-google-intent-secret"
const GOOGLE_MODE_KEY = "crm-google-mode"
const GOOGLE_PROMPT_KEY = "crm-google-prompted"
const GOOGLE_ERROR_KEY = "crm-google-error"

export function googleClientId() {
  return String(import.meta.env.VITE_GOOGLE_CLIENT_ID || "").trim()
}

export function googleAuthConfigured() {
  return Boolean(googleClientId())
}

export function rememberGoogleAttempt({ role, intentId = "", intentSecret = "", mode = "login" }) {
  if (typeof sessionStorage === "undefined") return
  if (isLoginRole(role)) sessionStorage.setItem(GOOGLE_ROLE_KEY, role)
  else sessionStorage.removeItem(GOOGLE_ROLE_KEY)
  if (intentId) sessionStorage.setItem(GOOGLE_INTENT_KEY, intentId)
  else sessionStorage.removeItem(GOOGLE_INTENT_KEY)
  if (intentSecret) sessionStorage.setItem(GOOGLE_INTENT_SECRET_KEY, intentSecret)
  else sessionStorage.removeItem(GOOGLE_INTENT_SECRET_KEY)
  sessionStorage.setItem(GOOGLE_MODE_KEY, mode === "register" ? "register" : "login")
}

export function storedGoogleAttempt() {
  if (typeof sessionStorage === "undefined") {
    return { role: "", intentId: "", intentSecret: "", mode: "login" }
  }
  return {
    role: sessionStorage.getItem(GOOGLE_ROLE_KEY) || "",
    intentId: sessionStorage.getItem(GOOGLE_INTENT_KEY) || "",
    intentSecret: sessionStorage.getItem(GOOGLE_INTENT_SECRET_KEY) || "",
    mode: sessionStorage.getItem(GOOGLE_MODE_KEY) === "register" ? "register" : "login",
  }
}

export function clearGoogleAttempt() {
  if (typeof sessionStorage === "undefined") return
  sessionStorage.removeItem(GOOGLE_ROLE_KEY)
  sessionStorage.removeItem(GOOGLE_INTENT_KEY)
  sessionStorage.removeItem(GOOGLE_INTENT_SECRET_KEY)
  sessionStorage.removeItem(GOOGLE_MODE_KEY)
}

export function markGooglePromptShown() {
  if (typeof sessionStorage === "undefined") return
  sessionStorage.setItem(GOOGLE_PROMPT_KEY, "1")
}

export function googlePromptAlreadyShown() {
  if (typeof sessionStorage === "undefined") return false
  return sessionStorage.getItem(GOOGLE_PROMPT_KEY) === "1"
}

export function clearGooglePromptShown() {
  if (typeof sessionStorage === "undefined") return
  sessionStorage.removeItem(GOOGLE_PROMPT_KEY)
}

export function rememberGoogleReturnError(message) {
  if (typeof sessionStorage === "undefined") return
  if (message) sessionStorage.setItem(GOOGLE_ERROR_KEY, message)
  else sessionStorage.removeItem(GOOGLE_ERROR_KEY)
}

export function consumeGoogleReturnError() {
  if (typeof sessionStorage === "undefined") return ""
  const message = sessionStorage.getItem(GOOGLE_ERROR_KEY) || ""
  sessionStorage.removeItem(GOOGLE_ERROR_KEY)
  return message
}

export async function createGoogleNonce() {
  const bytes = crypto.getRandomValues(new Uint8Array(32))
  const raw = btoa(String.fromCharCode(...bytes))
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(raw))
  const hashed = [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, "0")).join("")
  return { raw, hashed }
}

export function googleRedirectTo(role, mode) {
  const origin = window.location.origin
  const base = import.meta.env.BASE_URL || "/"
  if (mode === "register" && isPublicSignupRole(role)) {
    return `${origin}${base}signup/${role}`
  }
  if (isLoginRole(role)) return `${origin}${base}login/${role}`
  return `${origin}${base}login`
}

async function callRegisterAccount(body) {
  if (!supabase) return { error: "Supabase is not connected." }
  const { data, error } = await supabase.functions.invoke("register-account", { body })
  let payload = data
  if (error?.context && typeof error.context.json === "function") {
    try {
      payload = await error.context.json()
    } catch {
      payload = data
    }
  }
  if (error) {
    return { error: payload?.error || error.message || "The Google registration request could not be completed." }
  }
  if (payload?.error) return { error: payload.error }
  return payload || {}
}

export async function startGoogleRegistration(role) {
  return callRegisterAccount({ action: "start_google_registration", role })
}

export async function provisionGoogleRegistration({ intentId, intentSecret, role, idToken = "", authCode = "", nonce = "" }) {
  return callRegisterAccount({
    action: "provision_google_registration",
    intentId,
    intentSecret,
    role,
    idToken,
    authCode,
    nonce,
  })
}

export async function completeGoogleRegistration({ intentId, intentSecret, role, fullName, designation, companyName }) {
  return callRegisterAccount({
    action: "complete_google_registration",
    intentId,
    intentSecret,
    role,
    fullName,
    designation,
    companyName,
  })
}

export async function requestGoogleAuthCode() {
  const google = await loadGoogleIdentityScript()
  if (!google?.accounts?.oauth2?.initCodeClient) {
    throw new Error("Google sign-in could not be started.")
  }
  return new Promise((resolve, reject) => {
    const client = google.accounts.oauth2.initCodeClient({
      client_id: googleClientId(),
      scope: "openid email profile",
      ux_mode: "popup",
      callback: (response) => {
        if (response?.error || !response?.code) {
          reject(new Error("Google sign-in was cancelled."))
          return
        }
        resolve(response.code)
      },
    })
    client.requestCode()
  })
}

export function loadGoogleIdentityScript() {
  if (typeof document === "undefined") return Promise.reject(new Error("Google sign-in is unavailable."))
  if (window.google?.accounts?.id) return Promise.resolve(window.google)
  const existing = document.querySelector("script[data-crm-google-gis]")
  if (existing) {
    return new Promise((resolve, reject) => {
      existing.addEventListener("load", () => resolve(window.google), { once: true })
      existing.addEventListener("error", () => reject(new Error("Google sign-in could not be loaded.")), { once: true })
    })
  }
  return new Promise((resolve, reject) => {
    const script = document.createElement("script")
    script.src = "https://accounts.google.com/gsi/client"
    script.async = true
    script.defer = true
    script.dataset.crmGoogleGis = "true"
    script.onload = () => resolve(window.google)
    script.onerror = () => reject(new Error("Google sign-in could not be loaded."))
    document.head.appendChild(script)
  })
}

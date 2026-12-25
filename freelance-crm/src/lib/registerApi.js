import { supabase } from "./supabase.js"

const PUBLIC_SIGNUP_ROLES = ["developer", "employer"]

export function isPublicSignupRole(role) {
  return PUBLIC_SIGNUP_ROLES.includes(role)
}

export function signupPathForRole(role) {
  return isPublicSignupRole(role) ? `/signup/${role}` : "/login"
}

export function verifyEmailPath(role) {
  return isPublicSignupRole(role) ? `/signup/${role}/verify` : "/login"
}

export function setupPasswordPath(role) {
  return isPublicSignupRole(role) ? `/signup/${role}/password` : "/login"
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
    const message = payload?.error || error.message || "The registration request could not be completed."
    return { error: message, cooldownSeconds: payload?.cooldownSeconds || 0, status: error.context?.status }
  }
  if (payload?.error && !payload?.needsVerification) {
    return { error: payload.error, cooldownSeconds: payload.cooldownSeconds || 0 }
  }
  return payload || {}
}

export async function registerPublicAccount(payload) {
  return callRegisterAccount({ action: "register", ...payload })
}

export async function resendRegistrationOtp(email) {
  return callRegisterAccount({ action: "resend", email })
}

export async function verifyRegistrationOtp(email, token) {
  return callRegisterAccount({ action: "verify", email, token })
}

export async function setRegistrationPassword(payload) {
  return callRegisterAccount({ action: "set_password", ...payload })
}

export async function registrationCooldown(email) {
  return callRegisterAccount({ action: "status", email })
}

const SIGNUP_EMAIL_KEY = "crm-signup-email"
const SIGNUP_ROLE_KEY = "crm-signup-role"
const SIGNUP_MASK_KEY = "crm-signup-mask"

export function rememberSignupChallenge({ email, role, emailMasked }) {
  if (typeof sessionStorage === "undefined") return
  if (email) sessionStorage.setItem(SIGNUP_EMAIL_KEY, email)
  if (isPublicSignupRole(role)) sessionStorage.setItem(SIGNUP_ROLE_KEY, role)
  if (emailMasked) sessionStorage.setItem(SIGNUP_MASK_KEY, emailMasked)
}

export function storedSignupChallenge() {
  if (typeof sessionStorage === "undefined") return { email: "", role: "", emailMasked: "" }
  return {
    email: sessionStorage.getItem(SIGNUP_EMAIL_KEY) || "",
    role: sessionStorage.getItem(SIGNUP_ROLE_KEY) || "",
    emailMasked: sessionStorage.getItem(SIGNUP_MASK_KEY) || "",
  }
}

export function clearSignupChallenge() {
  if (typeof sessionStorage === "undefined") return
  sessionStorage.removeItem(SIGNUP_EMAIL_KEY)
  sessionStorage.removeItem(SIGNUP_ROLE_KEY)
  sessionStorage.removeItem(SIGNUP_MASK_KEY)
}

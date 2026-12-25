export const LOGIN_ROLES = ["admin", "developer", "client", "employer"]

export function homeForRole(role) {
  if (role === "developer") return "/work"
  if (role === "client") return "/portal"
  if (role === "employer") return "/company"
  return "/dashboard"
}

export function isLoginRole(role) {
  return LOGIN_ROLES.includes(role)
}

export function loginPathForRole(role) {
  return isLoginRole(role) ? `/login/${role}` : "/login"
}

const RECOVERY_ROLE_KEY = "crm-recovery-role"

export function forgotPasswordPath(role) {
  return isLoginRole(role) ? `/forgot-password?role=${role}` : "/forgot-password"
}

export function rememberRecoveryRole(role) {
  if (typeof sessionStorage === "undefined") return
  if (isLoginRole(role)) sessionStorage.setItem(RECOVERY_ROLE_KEY, role)
  else sessionStorage.removeItem(RECOVERY_ROLE_KEY)
}

export function storedRecoveryRole() {
  if (typeof sessionStorage === "undefined") return ""
  const role = sessionStorage.getItem(RECOVERY_ROLE_KEY) || ""
  return isLoginRole(role) ? role : ""
}

export function clearRecoveryRole() {
  if (typeof sessionStorage === "undefined") return
  sessionStorage.removeItem(RECOVERY_ROLE_KEY)
}

export function roleLabel(role) {
  if (role === "admin") return "Admin"
  if (role === "developer") return "Developer"
  if (role === "client") return "Client"
  if (role === "employer") return "Employer"
  return "No role"
}

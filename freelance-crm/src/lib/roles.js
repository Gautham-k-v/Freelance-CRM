export function homeForRole(role) {
  if (role === "developer") return "/work"
  if (role === "client") return "/portal"
  if (role === "employer") return "/company"
  return "/dashboard"
}

export function roleLabel(role) {
  if (role === "admin") return "Admin"
  if (role === "developer") return "Developer"
  if (role === "client") return "Client"
  if (role === "employer") return "Employer"
  return "No role"
}

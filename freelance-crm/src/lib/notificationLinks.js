const ADMIN_PREFIXES = [
  "/dashboard",
  "/clients",
  "/projects",
  "/developers",
  "/employers",
  "/tasks",
  "/messages",
  "/notifications",
  "/invoices",
  "/payment-requests",
  "/receipts",
  "/expenses",
  "/payments",
  "/reports",
  "/settings",
  "/profile",
]

const ROLE_PREFIXES = {
  admin: ADMIN_PREFIXES,
  client: ["/portal"],
  developer: ["/work"],
  employer: ["/company"],
}

export function notificationHref(path, role) {
  if (!isInternalPath(path)) return ""
  const prefixes = ROLE_PREFIXES[role] || []
  const pathOnly = path.split("?")[0].split("#")[0]
  const allowed = prefixes.some((prefix) => pathOnly === prefix || pathOnly.startsWith(`${prefix}/`))
  return allowed ? path : ""
}

function isInternalPath(path) {
  if (typeof path !== "string") return false
  if (!path.startsWith("/") || path.startsWith("//")) return false
  if (path.includes("\\") || path.includes("://") || path.includes("..")) return false
  return /^\/[A-Za-z0-9/_?&=.-]+$/.test(path)
}

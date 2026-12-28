const SENSITIVE = /jwt|bearer\s|service_role|apikey|api[_-]?key|password|secret|refresh_token|access_token/i
const RAW_BACKEND = /PGRST|SQLSTATE|duplicate key|violates|permission denied for|relation .* does not exist/i

export function safeToastText(value, fallback = "The operation could not be completed.") {
  const text = String(value || "").trim()
  if (!text) return fallback
  if (SENSITIVE.test(text) || RAW_BACKEND.test(text)) return fallback
  return text.slice(0, 180)
}

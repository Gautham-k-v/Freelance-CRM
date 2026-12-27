export function isPublicTrackingPath(pathname = "", baseUrl = "/") {
  const base = String(baseUrl || "/").replace(/\/$/, "")
  const path = String(pathname || "").replace(/\/$/, "") || "/"
  return path === `${base}/track` || path === "/track"
}

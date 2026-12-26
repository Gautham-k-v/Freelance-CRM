function currentUrl() {
  if (typeof window === "undefined") return null
  return new URL(window.location.href)
}

function hashParams() {
  const url = currentUrl()
  if (!url) return new URLSearchParams()
  return new URLSearchParams(url.hash.replace(/^#/, ""))
}

export function readAuthCallbackError() {
  const url = currentUrl()
  if (!url) return ""
  const hash = hashParams()
  const code = url.searchParams.get("error_code") || hash.get("error_code") || ""
  const description = url.searchParams.get("error_description") || hash.get("error_description") || ""
  const error = url.searchParams.get("error") || hash.get("error") || ""
  if (!code && !description && !error) return ""
  if (code === "otp_expired" || /expired/i.test(description)) {
    return "This sign-in link has expired. Start again."
  }
  return "Google sign-in could not be completed. Try again."
}

export function clearAuthCallbackParams() {
  const url = currentUrl()
  if (!url) return
  url.searchParams.delete("code")
  url.searchParams.delete("sb_flow_id")
  url.searchParams.delete("error")
  url.searchParams.delete("error_code")
  url.searchParams.delete("error_description")
  const nextHash = url.hash && /access_token|refresh_token|error/.test(url.hash) ? "" : url.hash
  window.history.replaceState(window.history.state, "", `${url.pathname}${url.search}${nextHash}`)
}

export function inviteHashSession() {
  const params = hashParams()
  const accessToken = params.get("access_token") || ""
  const refreshToken = params.get("refresh_token") || ""
  if (!accessToken || !refreshToken) return null
  return { access_token: accessToken, refresh_token: refreshToken }
}

export function readInviteLinkError() {
  const params = hashParams()
  if (params.get("access_token") || params.get("refresh_token")) return ""
  const code = params.get("error_code") || ""
  if (!code && !params.get("error")) return ""
  if (typeof window !== "undefined") {
    window.history.replaceState(null, "", `${window.location.pathname}${window.location.search}`)
  }
  if (code === "otp_expired") return "This invitation link has expired. Ask an administrator to send a new one."
  return "This invitation link is invalid or has already been used."
}

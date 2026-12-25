import { useEffect, useState } from "react"
import { Link, useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { clearRecoveryRole, forgotPasswordPath, loginPathForRole, storedRecoveryRole } from "../lib/roles.js"
import { supabase } from "../lib/supabase.js"

const recoveryVerifications = new Map()

function verifyRecoveryOnce(tokenHash) {
  let pending = recoveryVerifications.get(tokenHash)
  if (!pending) {
    pending = supabase.auth.verifyOtp({ token_hash: tokenHash, type: "recovery" })
    recoveryVerifications.set(tokenHash, pending)
  }
  return pending
}

function recoveryFailureMessage(error) {
  const code = error?.code || ""
  const text = error?.message || ""
  if (code === "otp_expired" || /expired/i.test(text)) {
    return "This reset link has expired. Request a new one."
  }
  return "This reset link is invalid or has already been used."
}

function clearRecoveryToken() {
  const url = new URL(window.location.href)
  url.searchParams.delete("token_hash")
  url.searchParams.delete("type")
  window.history.replaceState(window.history.state, "", `${url.pathname}${url.search}${url.hash}`)
}

function readRecoveryLink() {
  if (!supabase) return { status: "error", message: "Supabase is not connected." }
  const params = new URLSearchParams(window.location.search)
  const tokenHash = params.get("token_hash") || ""
  const type = params.get("type") || ""
  const errorCode = params.get("error_code") || ""
  if (errorCode === "otp_expired") return { status: "error", message: "This reset link has expired. Request a new one." }
  if (!tokenHash && !type && !errorCode && !params.get("error")) return { status: "idle" }
  if (params.get("error") || type !== "recovery" || !tokenHash) {
    return { status: "error", message: "This reset link is invalid or has already been used." }
  }
  return { status: "verify", tokenHash }
}

export default function ResetPasswordPage() {
  const { updatePassword, signOut } = useAuth()
  const navigate = useNavigate()
  const [recoveryLink] = useState(readRecoveryLink)
  const [ready, setReady] = useState(false)
  const [password, setPassword] = useState("")
  const [confirm, setConfirm] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [linkError, setLinkError] = useState(recoveryLink.status === "error" ? recoveryLink.message : "")
  const [error, setError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  usePageTitle("Choose a new password")

  useEffect(() => {
    if (recoveryLink.status !== "verify") return undefined
    let active = true
    verifyRecoveryOnce(recoveryLink.tokenHash).then(({ data, error: verifyError }) => {
      if (!active) return
      if (verifyError || !data?.session) {
        setLinkError(recoveryFailureMessage(verifyError))
        return
      }
      clearRecoveryToken()
      setReady(true)
    })
    return () => {
      active = false
    }
  }, [recoveryLink])

  async function onSubmit(event) {
    event.preventDefault()
    if (password.length < 8) {
      setError("Password must be at least 8 characters.")
      return
    }
    if (password !== confirm) {
      setError("The passwords do not match.")
      return
    }
    setError("")
    setSubmitting(true)
    const message = await updatePassword(password)
    setSubmitting(false)
    if (message) {
      setError(message)
      return
    }
    await signOut()
    const role = storedRecoveryRole()
    clearRecoveryRole()
    navigate(loginPathForRole(role), { replace: true, state: { reset: true } })
  }

  const subtitle = linkError
    ? linkError
    : ready
      ? "This replaces the password for your workspace account."
      : "Open the reset link from your email on this device."

  return (
    <AuthScreen title={linkError ? "Reset link unavailable" : "Choose a new password"} subtitle={subtitle}>
      {ready ? (
        <form className="auth-form" onSubmit={onSubmit} noValidate>
          <div className={`field ${error ? "has-error" : ""}`}>
            <label htmlFor="new-password">
              New password <span className="req">*</span>
            </label>
            <div className="password-field">
              <input
                id="new-password"
                type={showPassword ? "text" : "password"}
                autoComplete="new-password"
                value={password}
                onChange={(event) => setPassword(event.target.value)}
              />
              <button
                type="button"
                className="btn btn-ghost password-toggle"
                onClick={() => setShowPassword((value) => !value)}
              >
                {showPassword ? "Hide" : "Show"}
              </button>
            </div>
          </div>
          <div className="field">
            <label htmlFor="confirm-password">
              Confirm password <span className="req">*</span>
            </label>
            <input
              id="confirm-password"
              type={showPassword ? "text" : "password"}
              autoComplete="new-password"
              value={confirm}
              onChange={(event) => setConfirm(event.target.value)}
            />
            {error ? <p className="field-error">{error}</p> : null}
          </div>
          <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
            {submitting ? "Saving…" : "Update password"}
          </PrimaryButton>
        </form>
      ) : linkError ? (
        <p>
          <Link to={forgotPasswordPath(storedRecoveryRole())}>Request a new reset link</Link>
        </p>
      ) : null}
    </AuthScreen>
  )
}

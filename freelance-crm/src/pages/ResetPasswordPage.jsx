import { useEffect, useState } from "react"
import { useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { supabase } from "../lib/supabase.js"

export default function ResetPasswordPage() {
  const { updatePassword, signOut } = useAuth()
  const navigate = useNavigate()
  const [ready, setReady] = useState(false)
  const [password, setPassword] = useState("")
  const [confirm, setConfirm] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [error, setError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  usePageTitle("Choose a new password")

  useEffect(() => {
    if (!supabase) return undefined
    let active = true
    supabase.auth.getSession().then(({ data }) => {
      if (active && data.session) setReady(true)
    })
    const { data } = supabase.auth.onAuthStateChange((event, session) => {
      if (event === "PASSWORD_RECOVERY" || session) setReady(true)
    })
    return () => {
      active = false
      data.subscription.unsubscribe()
    }
  }, [])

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
    navigate("/login", { replace: true, state: { reset: true } })
  }

  return (
    <AuthScreen
      title="Choose a new password"
      subtitle={ready ? "This replaces the password for your workspace account." : "Open the reset link from your email on this device."}
    >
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
      ) : null}
    </AuthScreen>
  )
}

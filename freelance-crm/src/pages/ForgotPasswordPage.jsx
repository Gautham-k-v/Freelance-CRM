import { useEffect, useState } from "react"
import { Link, useSearchParams } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { isLoginRole, loginPathForRole, rememberRecoveryRole, storedRecoveryRole } from "../lib/roles.js"

const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

export default function ForgotPasswordPage() {
  const { requestPasswordReset } = useAuth()
  const [params] = useSearchParams()
  const requestedRole = params.get("role") || ""
  const role = isLoginRole(requestedRole) ? requestedRole : storedRecoveryRole()
  const [email, setEmail] = useState("")
  const [error, setError] = useState("")
  const [sent, setSent] = useState(false)
  const [submitting, setSubmitting] = useState(false)
  usePageTitle("Reset password")

  useEffect(() => {
    rememberRecoveryRole(role)
  }, [role])

  async function onSubmit(event) {
    event.preventDefault()
    if (!email.trim()) {
      setError("Email is required.")
      return
    }
    if (!emailPattern.test(email.trim())) {
      setError("Enter a valid email address.")
      return
    }
    setError("")
    setSubmitting(true)
    rememberRecoveryRole(role)
    const message = await requestPasswordReset(email)
    setSubmitting(false)
    if (message) {
      setError(message)
      return
    }
    setSent(true)
  }

  return (
    <AuthScreen
      title="Reset your password"
      subtitle="Enter the email on the account. If it matches, Supabase will send a reset link."
      footer={
        <p>
          <Link to={loginPathForRole(role)}>Back to sign in</Link>
        </p>
      }
    >
      {sent ? (
        <p className="save-note" role="status">
          If an account exists for that email, a reset link is on its way.
        </p>
      ) : (
        <form className="auth-form" onSubmit={onSubmit} noValidate>
          <div className={`field ${error ? "has-error" : ""}`}>
            <label htmlFor="reset-email">
              Email <span className="req">*</span>
            </label>
            <input
              id="reset-email"
              type="email"
              autoComplete="email"
              value={email}
              aria-invalid={Boolean(error)}
              onChange={(event) => setEmail(event.target.value)}
            />
            {error ? <p className="field-error">{error}</p> : null}
          </div>
          <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
            {submitting ? "Sending…" : "Send reset link"}
          </PrimaryButton>
        </form>
      )}
    </AuthScreen>
  )
}

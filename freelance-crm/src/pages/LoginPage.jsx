import { useState } from "react"
import { Link, useLocation } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import GoogleAuthPanel from "../components/GoogleAuthPanel.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { LOGIN_ROLES, forgotPasswordPath, loginPathForRole, roleLabel } from "../lib/roles.js"
import { isPublicSignupRole, signupPathForRole } from "../lib/registerApi.js"

const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

export default function LoginPage({ expectedRole }) {
  const { signIn } = useAuth()
  const location = useLocation()
  const [email, setEmail] = useState("")
  const [password, setPassword] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [remember, setRemember] = useState(true)
  const [errors, setErrors] = useState({})
  const [formError, setFormError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  const roleName = roleLabel(expectedRole)
  usePageTitle(`${roleName} sign in`)

  function validate() {
    const next = {}
    if (!email.trim()) next.email = "Email is required."
    else if (!emailPattern.test(email.trim())) next.email = "Enter a valid email address."
    if (!password) next.password = "Password is required."
    else if (password.length < 8) next.password = "Password must be at least 8 characters."
    return next
  }

  async function onSubmit(event) {
    event.preventDefault()
    const next = validate()
    setErrors(next)
    setFormError("")
    if (Object.keys(next).length) return
    setSubmitting(true)
    const message = await signIn({ email, password, remember, expectedRole })
    setSubmitting(false)
    if (message) setFormError(message)
  }

  return (
    <AuthScreen
      title={`${roleName} sign in`}
      subtitle={`Sign in with Google or the email and password for your ${roleName.toLowerCase()} account.`}
      footer={
        <p>
          Need a reset link? <Link to={forgotPasswordPath(expectedRole)}>Forgot password</Link>
        </p>
      }
    >
      {location.state?.reset ? (
        <p className="save-note" role="status">
          Password updated. Sign in with the new password.
        </p>
      ) : null}
      {location.state?.verified ? (
        <p className="save-note" role="status">
          Email verified. Sign in to see the approval status.
        </p>
      ) : null}
      <form className="auth-form" onSubmit={onSubmit} noValidate>
        <div className={`field ${errors.email ? "has-error" : ""}`}>
          <label htmlFor="login-email">
            Email <span className="req">*</span>
          </label>
          <input
            id="login-email"
            type="email"
            autoComplete="email"
            value={email}
            aria-invalid={Boolean(errors.email)}
            onChange={(event) => setEmail(event.target.value)}
          />
          {errors.email ? <p className="field-error">{errors.email}</p> : null}
        </div>
        <div className={`field ${errors.password ? "has-error" : ""}`}>
          <label htmlFor="login-password">
            Password <span className="req">*</span>
          </label>
          <div className="password-field">
            <input
              id="login-password"
              type={showPassword ? "text" : "password"}
              autoComplete="current-password"
              value={password}
              aria-invalid={Boolean(errors.password)}
              onChange={(event) => setPassword(event.target.value)}
            />
            <button
              type="button"
              className="btn btn-ghost password-toggle"
              onClick={() => setShowPassword((value) => !value)}
              aria-pressed={showPassword}
            >
              {showPassword ? "Hide" : "Show"}
            </button>
          </div>
          {errors.password ? <p className="field-error">{errors.password}</p> : null}
        </div>
        <div className="auth-row">
          <label className="check-row">
            <input type="checkbox" checked={remember} onChange={(event) => setRemember(event.target.checked)} />
            Remember me
          </label>
          <Link to={forgotPasswordPath(expectedRole)}>Forgot password</Link>
        </div>
        {formError ? (
          <p className="form-banner" role="alert">
            {formError}
          </p>
        ) : null}
        <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
          {submitting ? "Signing in…" : "Sign in"}
        </PrimaryButton>
      </form>
      <GoogleAuthPanel role={expectedRole} mode="login" remember={remember} />
      {isPublicSignupRole(expectedRole) ? (
        <p className="auth-footer">
          Need an account? <Link to={signupPathForRole(expectedRole)}>Create {expectedRole === "employer" ? "an" : "a"} {roleName.toLowerCase()} account</Link>
        </p>
      ) : null}
      <nav className="login-role-switch" aria-label="Other sign-in pages">
        <Link to="/login">All sign-in pages</Link>
        {LOGIN_ROLES.filter((role) => role !== expectedRole).map((role) => (
          <Link key={role} to={loginPathForRole(role)}>
            {roleLabel(role)}
          </Link>
        ))}
      </nav>
    </AuthScreen>
  )
}

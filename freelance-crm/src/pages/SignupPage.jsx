import { useState } from "react"
import { Link, useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loginPathForRole, roleLabel } from "../lib/roles.js"
import { isPublicSignupRole, registerPublicAccount, rememberSignupChallenge, verifyEmailPath } from "../lib/registerApi.js"

const emailPattern = /^[^\s@]+@[^\s@]+\.[^\s@]+$/

export default function SignupPage({ role }) {
  const navigate = useNavigate()
  const roleName = roleLabel(role)
  const [fullName, setFullName] = useState("")
  const [email, setEmail] = useState("")
  const [password, setPassword] = useState("")
  const [confirm, setConfirm] = useState("")
  const [detail, setDetail] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [errors, setErrors] = useState({})
  const [formError, setFormError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  usePageTitle(`${roleName} registration`)

  function validate() {
    const next = {}
    if (!fullName.trim()) next.fullName = "Name is required."
    if (!email.trim()) next.email = "Email is required."
    else if (!emailPattern.test(email.trim())) next.email = "Enter a valid email address."
    if (!password) next.password = "Password is required."
    else if (password.length < 8) next.password = "Password must be at least 8 characters."
    if (!confirm) next.confirm = "Confirm the password."
    else if (password !== confirm) next.confirm = "The passwords do not match."
    return next
  }

  async function onSubmit(event) {
    event.preventDefault()
    if (submitting) return
    const next = validate()
    setErrors(next)
    setFormError("")
    if (Object.keys(next).length) return
    setSubmitting(true)
    const result = await registerPublicAccount({
      role,
      fullName: fullName.trim(),
      email: email.trim(),
      password,
      confirmPassword: confirm,
      designation: role === "developer" ? detail.trim() : "",
      companyName: role === "employer" ? detail.trim() : "",
    })
    setSubmitting(false)
    if (result.error && !result.needsVerification) {
      setFormError(result.error)
      return
    }
    rememberSignupChallenge({
      email: email.trim().toLowerCase(),
      role,
      emailMasked: result.emailMasked,
    })
    navigate(verifyEmailPath(role), { replace: true, state: { registered: true, deliveryError: result.error || "" } })
  }

  if (!isPublicSignupRole(role)) {
    return (
      <AuthScreen title="Registration unavailable" subtitle="Public registration is available only for developer and employer accounts.">
        <PrimaryButton onClick={() => navigate("/login")}>Back to sign in</PrimaryButton>
      </AuthScreen>
    )
  }

  return (
    <AuthScreen
      title={`${roleName} registration`}
      subtitle={
        role === "developer"
          ? "Create a developer account. Confirm the email, then wait for an administrator to approve access."
          : "Create an employer account. Confirm the email, then wait for an administrator to approve access."
      }
      footer={
        <p>
          Already have an account? <Link to={loginPathForRole(role)}>Sign in</Link>
        </p>
      }
    >
      <form className="auth-form" onSubmit={onSubmit} noValidate>
        <div className={`field ${errors.fullName ? "has-error" : ""}`}>
          <label htmlFor="signup-name">
            Full name <span className="req">*</span>
          </label>
          <input
            id="signup-name"
            autoComplete="name"
            value={fullName}
            aria-invalid={Boolean(errors.fullName)}
            onChange={(event) => setFullName(event.target.value)}
          />
          {errors.fullName ? <p className="field-error">{errors.fullName}</p> : null}
        </div>
        <div className={`field ${errors.email ? "has-error" : ""}`}>
          <label htmlFor="signup-email">
            Email <span className="req">*</span>
          </label>
          <input
            id="signup-email"
            type="email"
            autoComplete="email"
            value={email}
            aria-invalid={Boolean(errors.email)}
            onChange={(event) => setEmail(event.target.value)}
          />
          {errors.email ? <p className="field-error">{errors.email}</p> : null}
        </div>
        <div className="field">
          <label htmlFor="signup-detail">{role === "developer" ? "Designation" : "Company name"}</label>
          <input
            id="signup-detail"
            autoComplete={role === "employer" ? "organization" : "organization-title"}
            value={detail}
            onChange={(event) => setDetail(event.target.value)}
          />
        </div>
        <div className={`field ${errors.password ? "has-error" : ""}`}>
          <label htmlFor="signup-password">
            Password <span className="req">*</span>
          </label>
          <div className="password-field">
            <input
              id="signup-password"
              type={showPassword ? "text" : "password"}
              autoComplete="new-password"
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
        <div className={`field ${errors.confirm ? "has-error" : ""}`}>
          <label htmlFor="signup-confirm">
            Confirm password <span className="req">*</span>
          </label>
          <input
            id="signup-confirm"
            type={showPassword ? "text" : "password"}
            autoComplete="new-password"
            value={confirm}
            aria-invalid={Boolean(errors.confirm)}
            onChange={(event) => setConfirm(event.target.value)}
          />
          {errors.confirm ? <p className="field-error">{errors.confirm}</p> : null}
        </div>
        {formError ? (
          <p className="form-banner" role="alert">
            {formError}
          </p>
        ) : null}
        <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
          {submitting ? "Creating account…" : "Create account"}
        </PrimaryButton>
      </form>
    </AuthScreen>
  )
}

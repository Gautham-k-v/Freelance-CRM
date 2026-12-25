import { useState } from "react"
import { Link, useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import GoogleAuthPanel from "../components/GoogleAuthPanel.jsx"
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
  const [detail, setDetail] = useState("")
  const [errors, setErrors] = useState({})
  const [formError, setFormError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  usePageTitle(`${roleName} registration`)

  function validate() {
    const next = {}
    if (!fullName.trim()) next.fullName = "Name is required."
    if (!email.trim()) next.email = "Email is required."
    else if (!emailPattern.test(email.trim())) next.email = "Enter a valid email address."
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
          ? "Create a developer account with email verification or a verified Google account, then wait for an administrator to approve access."
          : "Create an employer account with email verification or a verified Google account, then wait for an administrator to approve access."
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
        {formError ? (
          <p className="form-banner" role="alert">
            {formError}
          </p>
        ) : null}
        <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
          {submitting ? "Creating account…" : "Create account"}
        </PrimaryButton>
      </form>
      <GoogleAuthPanel role={role} mode="register" />
    </AuthScreen>
  )
}

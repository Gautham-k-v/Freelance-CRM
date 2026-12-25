import { useState } from "react"
import { Link, useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { isPublicSignupRole, setRegistrationPassword, verifyEmailPath } from "../lib/registerApi.js"
import { loginPathForRole, roleLabel } from "../lib/roles.js"
import { supabase } from "../lib/supabase.js"

export default function SetupPasswordPage({ role }) {
  const { ready, session, profile, refreshProfile, signOut } = useAuth()
  const navigate = useNavigate()
  const [password, setPassword] = useState("")
  const [confirm, setConfirm] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [error, setError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  usePageTitle("Choose your password")

  const publicPending = Boolean(
    profile?.account_origin === "public" && profile?.role === role && profile?.status === "pending_verification",
  )
  const alreadyWaiting = Boolean(
    profile?.account_origin === "public" && profile?.role === role && profile?.status === "pending_approval",
  )

  async function onSubmit(event) {
    event.preventDefault()
    if (submitting) return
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
    const result = await setRegistrationPassword({
      password,
      confirmPassword: confirm,
      userId: session?.user?.id || "",
    })
    if (result.error) {
      setSubmitting(false)
      setError(result.error)
      return
    }
    if (result.session?.access_token && result.session?.refresh_token && supabase) {
      await supabase.auth.setSession({
        access_token: result.session.access_token,
        refresh_token: result.session.refresh_token,
      })
    }
    await refreshProfile()
    setSubmitting(false)
    if (result.session?.access_token) navigate("/", { replace: true })
    else navigate(loginPathForRole(role), { replace: true, state: { passwordSaved: true } })
  }

  if (!isPublicSignupRole(role)) {
    return (
      <AuthScreen title="Password setup unavailable" subtitle="Public registration is available only for developer and employer accounts.">
        <PrimaryButton onClick={() => navigate("/login")}>Back to sign in</PrimaryButton>
      </AuthScreen>
    )
  }

  if (!ready) {
    return (
      <AuthScreen title="Checking password setup" subtitle="The workspace stays closed until this account finishes registration.">
        <p className="auth-status" role="status">One moment…</p>
      </AuthScreen>
    )
  }

  if (!session) {
    return (
      <AuthScreen
        title="Verify your email first"
        subtitle="Open the verification page on this device after confirming the email. Password setup needs that verified session."
      >
        <PrimaryButton onClick={() => navigate(verifyEmailPath(role), { replace: true })}>Enter verification code</PrimaryButton>
      </AuthScreen>
    )
  }

  if (alreadyWaiting) {
    return (
      <AuthScreen title="Waiting for approval" subtitle="The password is saved. An administrator still needs to approve this account.">
        <PrimaryButton onClick={() => navigate("/", { replace: true })}>Continue</PrimaryButton>
      </AuthScreen>
    )
  }

  if (!publicPending) {
    return (
      <AuthScreen title="Password setup unavailable" subtitle="This session is not waiting to choose a registration password.">
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }

  return (
    <AuthScreen
      title="Choose your password"
      subtitle={`The email is verified. Choose a password for this ${roleLabel(role).toLowerCase()} account. The workspace stays closed until an administrator approves it.`}
      footer={
        <p>
          Need to sign in later? <Link to={loginPathForRole(role)}>Back to sign in</Link>
        </p>
      }
    >
      <form className="auth-form" onSubmit={onSubmit} noValidate>
        <div className={`field ${error ? "has-error" : ""}`}>
          <label htmlFor="setup-password">
            Password <span className="req">*</span>
          </label>
          <div className="password-field">
            <input
              id="setup-password"
              type={showPassword ? "text" : "password"}
              autoComplete="new-password"
              value={password}
              aria-invalid={Boolean(error)}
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
        </div>
        <div className="field">
          <label htmlFor="setup-confirm">
            Confirm password <span className="req">*</span>
          </label>
          <input
            id="setup-confirm"
            type={showPassword ? "text" : "password"}
            autoComplete="new-password"
            value={confirm}
            onChange={(event) => setConfirm(event.target.value)}
          />
        </div>
        {error ? (
          <p className="form-banner" role="alert">
            {error}
          </p>
        ) : null}
        <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
          {submitting ? "Saving…" : "Save password"}
        </PrimaryButton>
      </form>
    </AuthScreen>
  )
}

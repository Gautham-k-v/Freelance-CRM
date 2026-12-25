import { useEffect, useState } from "react"
import { Link, useLocation, useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loginPathForRole, roleLabel } from "../lib/roles.js"
import {
  clearSignupChallenge,
  isPublicSignupRole,
  registrationCooldown,
  resendRegistrationOtp,
  setupPasswordPath,
  storedSignupChallenge,
  verifyRegistrationOtp,
} from "../lib/registerApi.js"
import { supabase } from "../lib/supabase.js"

export default function VerifyEmailPage({ role }) {
  const { refreshProfile, profile } = useAuth()
  const location = useLocation()
  const navigate = useNavigate()
  const stored = storedSignupChallenge()
  const email = stored.email || (profile?.account_origin === "public" ? profile.email : "")
  const masked = stored.emailMasked || (email ? `${email.slice(0, 1)}***@${email.split("@")[1] || ""}` : "your email")
  const [token, setToken] = useState("")
  const [error, setError] = useState(location.state?.deliveryError || "")
  const [notice, setNotice] = useState(location.state?.registered ? "Enter the 6-digit code from the verification email." : "")
  const [submitting, setSubmitting] = useState(false)
  const [resending, setResending] = useState(false)
  const [cooldown, setCooldown] = useState(0)
  usePageTitle("Verify email")

  useEffect(() => {
    if (!email) return undefined
    let active = true
    registrationCooldown(email).then((result) => {
      if (active && result.cooldownSeconds) setCooldown(result.cooldownSeconds)
    })
    return () => {
      active = false
    }
  }, [email])

  useEffect(() => {
    if (cooldown <= 0) return undefined
    const timer = window.setInterval(() => {
      setCooldown((value) => Math.max(0, value - 1))
    }, 1000)
    return () => window.clearInterval(timer)
  }, [cooldown])

  async function onSubmit(event) {
    event.preventDefault()
    if (submitting) return
    const code = token.replace(/\s/g, "")
    if (!/^\d{6}$/.test(code)) {
      setError("Enter the 6-digit verification code.")
      return
    }
    setError("")
    setSubmitting(true)
    const result = await verifyRegistrationOtp(email, code)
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
      await refreshProfile()
    }
    clearSignupChallenge()
    setSubmitting(false)
    if (result.session?.access_token) navigate(setupPasswordPath(role), { replace: true })
    else navigate(loginPathForRole(role), { replace: true, state: { verified: true } })
  }

  async function onResend() {
    if (resending || cooldown > 0 || !email) return
    setResending(true)
    setError("")
    const result = await resendRegistrationOtp(email)
    setResending(false)
    if (result.error) {
      setError(result.error)
      if (result.cooldownSeconds) setCooldown(result.cooldownSeconds)
      return
    }
    setNotice("If this registration is still waiting, a new code is on its way.")
    setCooldown(result.cooldownSeconds || 30)
  }

  if (!isPublicSignupRole(role) || !email) {
    return (
      <AuthScreen title="Verification unavailable" subtitle="Start registration again so this browser can match the verification code to the account.">
        <PrimaryButton onClick={() => navigate(isPublicSignupRole(role) ? `/signup/${role}` : "/login")}>Back to registration</PrimaryButton>
      </AuthScreen>
    )
  }

  return (
    <AuthScreen
      title="Verify your email"
      subtitle={`Enter the 6-digit code sent to ${masked}. After verification you will choose a password for this ${roleLabel(role).toLowerCase()} account.`}
      footer={
        <p>
          Need to start over? <Link to={`/signup/${role}`}>Return to registration</Link>
        </p>
      }
    >
      {notice ? (
        <p className="save-note" role="status">
          {notice}
        </p>
      ) : null}
      <form className="auth-form" onSubmit={onSubmit} noValidate>
        <div className={`field ${error ? "has-error" : ""}`}>
          <label htmlFor="signup-otp">
            Verification code <span className="req">*</span>
          </label>
          <input
            id="signup-otp"
            className="otp-input"
            inputMode="numeric"
            autoComplete="one-time-code"
            pattern="[0-9]*"
            maxLength={6}
            value={token}
            aria-invalid={Boolean(error)}
            onChange={(event) => setToken(event.target.value.replace(/[^\d]/g, "").slice(0, 6))}
            onPaste={(event) => {
              const pasted = event.clipboardData.getData("text").replace(/[^\d]/g, "").slice(0, 6)
              if (!pasted) return
              event.preventDefault()
              setToken(pasted)
            }}
          />
        </div>
        {error ? (
          <p className="form-banner" role="alert">
            {error}
          </p>
        ) : null}
        <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
          {submitting ? "Verifying…" : "Verify email"}
        </PrimaryButton>
      </form>
      <button type="button" className="btn btn-ghost auth-submit" onClick={onResend} disabled={resending || cooldown > 0}>
        {resending ? "Sending…" : cooldown > 0 ? `Resend code in ${cooldown}s` : "Resend code"}
      </button>
    </AuthScreen>
  )
}

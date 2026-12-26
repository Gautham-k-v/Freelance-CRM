import { useEffect, useState } from "react"
import { useNavigate } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { accountHold } from "../lib/accountStatus.js"
import { clearAuthCallbackParams, inviteHashSession, readInviteLinkError } from "../lib/authCallback.js"
import { activateInvitedAccount } from "../lib/inviteActivation.js"
import { homeForRole } from "../lib/roles.js"
import { supabase } from "../lib/supabase.js"

const INVITED_ROLES = ["client", "developer", "employer"]

export default function AcceptInvitePage() {
  const { ready, session, profile, profileIssue, updatePassword, refreshProfile, signOut } = useAuth()
  const navigate = useNavigate()
  const [linkError, setLinkError] = useState(readInviteLinkError)
  const [inviteReady, setInviteReady] = useState(() => !inviteHashSession())
  const [password, setPassword] = useState("")
  const [confirm, setConfirm] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [error, setError] = useState("")
  const [submitting, setSubmitting] = useState(false)
  usePageTitle("Choose your password")

  useEffect(() => {
    const tokens = inviteHashSession()
    if (!tokens || !supabase) return undefined
    let active = true
    supabase.auth.setSession(tokens).then(async ({ data, error: sessionError }) => {
      if (!active) return
      if (sessionError || !data.session?.user?.id) {
        setLinkError("This invitation link is invalid or has already been used.")
        setInviteReady(true)
        return
      }
      const { data: inviteProfile } = await supabase
        .from("profiles")
        .select("role, status, account_origin")
        .eq("id", data.session.user.id)
        .maybeSingle()
      const invitedProfile = Boolean(
        inviteProfile?.status === "pending_approval"
        && INVITED_ROLES.includes(inviteProfile.role)
        && inviteProfile.account_origin !== "public",
      )
      if (!invitedProfile) {
        await supabase.auth.signOut()
        if (!active) return
        setLinkError("This invitation link is invalid or has already been used.")
        setInviteReady(true)
        return
      }
      clearAuthCallbackParams()
      setInviteReady(true)
    })
    return () => {
      active = false
    }
  }, [])

  const invited = Boolean(
    profile?.status === "pending_approval" && INVITED_ROLES.includes(profile.role) && profile.account_origin !== "public",
  )

  useEffect(() => {
    if (!ready || linkError || !session || !profile) return
    if (profile.status === "active" && profile.role) navigate(homeForRole(profile.role), { replace: true })
  }, [ready, linkError, session, profile, navigate])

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
    const saved = await updatePassword(password)
    if (saved) {
      setSubmitting(false)
      setError(saved)
      return
    }
    const activated = await activateInvitedAccount()
    if (activated) {
      setSubmitting(false)
      setError(activated)
      return
    }
    const nextProfile = await refreshProfile()
    setSubmitting(false)
    if (nextProfile?.status !== "active" || !nextProfile.role) {
      setError("The password was saved, but the workspace is not open yet.")
      return
    }
    navigate(homeForRole(nextProfile.role), { replace: true })
  }

  if (linkError) {
    return (
      <AuthScreen title="Invitation link unavailable" subtitle={linkError}>
        <PrimaryButton onClick={() => navigate("/login", { replace: true })}>Back to sign in</PrimaryButton>
      </AuthScreen>
    )
  }

  if (!ready || !inviteReady) {
    return (
      <AuthScreen title="Checking your invitation" subtitle="The workspace stays closed until the invitation is confirmed.">
        <p className="auth-status" role="status">One moment…</p>
      </AuthScreen>
    )
  }

  if (!session) {
    return (
      <AuthScreen title="Open your invitation" subtitle="Open the invitation link from your email on this device.">
        <PrimaryButton onClick={() => navigate("/login", { replace: true })}>Back to sign in</PrimaryButton>
      </AuthScreen>
    )
  }

  if (profileIssue || !profile?.role) {
    return (
      <AuthScreen title="Account setup needed" subtitle={profileIssue || "An administrator still needs to finish this account."}>
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }

  if (profile.status === "active") {
    return (
      <AuthScreen title="Opening your workspace" subtitle="One moment…">
        <p className="auth-status" role="status">One moment…</p>
      </AuthScreen>
    )
  }

  if (!invited) {
    const hold = accountHold(profile.status)
    return (
      <AuthScreen title={hold.title} subtitle={hold.subtitle}>
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }

  return (
    <AuthScreen title="Choose your password" subtitle="This password opens your workspace. The invitation stays closed until it is saved.">
      <form className="auth-form" onSubmit={onSubmit} noValidate>
        <div className={`field ${error ? "has-error" : ""}`}>
          <label htmlFor="invite-password">
            Password <span className="req">*</span>
          </label>
          <div className="password-field">
            <input
              id="invite-password"
              type={showPassword ? "text" : "password"}
              autoComplete="new-password"
              value={password}
              onChange={(event) => setPassword(event.target.value)}
            />
            <button type="button" className="btn btn-ghost password-toggle" onClick={() => setShowPassword((value) => !value)}>
              {showPassword ? "Hide" : "Show"}
            </button>
          </div>
        </div>
        <div className="field">
          <label htmlFor="invite-confirm">
            Confirm password <span className="req">*</span>
          </label>
          <input
            id="invite-confirm"
            type={showPassword ? "text" : "password"}
            autoComplete="new-password"
            value={confirm}
            onChange={(event) => setConfirm(event.target.value)}
          />
          {error ? <p className="field-error">{error}</p> : null}
        </div>
        <PrimaryButton type="submit" className="auth-submit" disabled={submitting}>
          {submitting ? "Saving…" : "Save password"}
        </PrimaryButton>
      </form>
    </AuthScreen>
  )
}

import { Link, Navigate, Outlet } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { accountHoldForProfile } from "../lib/accountStatus.js"
import { homeForRole } from "../lib/roles.js"
import AuthScreen from "./AuthScreen.jsx"
import PrimaryButton from "./PrimaryButton.jsx"
import AccountDecisionNotice from "./approval/AccountDecisionNotice.jsx"

export function AuthGate() {
  return (
    <AuthScreen title="Checking your session" subtitle="The workspace stays hidden until sign-in is confirmed.">
      <p className="auth-status" role="status">
        One moment…
      </p>
    </AuthScreen>
  )
}

export function RequireAuth() {
  const { ready, session, profile, profileIssue, signOut } = useAuth()

  if (!ready) return <AuthGate />
  if (!session) return <Navigate to="/login" replace />
  if (profileIssue) {
    return (
      <AuthScreen title="Account setup needed" subtitle={profileIssue}>
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }
  if (profile?.role && profile.status !== "active") {
    const hold = accountHoldForProfile(profile)
    return (
      <AuthScreen title={hold.title} subtitle={hold.subtitle}>
        {hold.setupPath ? (
          <p className="auth-status">
            <Link to={hold.setupPath}>{hold.setupPath === "/accept-invite" || hold.setupPath?.endsWith("/password") ? "Choose a password" : "Enter verification code"}</Link>
          </p>
        ) : null}
        <AccountDecisionNotice status={profile.status} userId={profile.id} />
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }
  if (!profile?.role) {
    return (
      <AuthScreen
        title="No role assigned"
        subtitle="An administrator needs to set this account as an admin, developer, client, or employer before the workspace can open."
      >
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }
  return <Outlet />
}

export function RequireRole({ allow, children }) {
  const { profile } = useAuth()
  if (!allow.includes(profile?.role)) return <Navigate to={homeForRole(profile?.role)} replace />
  return children || <Outlet />
}

export function GuestOnly({ children }) {
  const { ready, session, profile, profileIssue, signingIn } = useAuth()
  if (!ready) return <AuthGate />
  const active = Boolean(session && !profileIssue && profile?.role && profile.status === "active")
  const hold = Boolean(session && !profileIssue && profile?.role && profile.status !== "active")
  const blocked = Boolean(session && (profileIssue || !profile?.role))
  if (!signingIn && active) return <Navigate to={homeForRole(profile.role)} replace />
  if (!signingIn && (hold || blocked)) return <Navigate to="/" replace />
  return (
    <>
      {signingIn && session ? <AuthGate /> : null}
      <div hidden={Boolean(signingIn && session)}>{children}</div>
    </>
  )
}

export function RoleRedirect() {
  const { ready, session, profile } = useAuth()
  if (!ready) return <AuthGate />
  if (!session) return <Navigate to="/login" replace />
  return <Navigate to={homeForRole(profile?.role)} replace />
}

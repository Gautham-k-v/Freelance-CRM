import { Link, Navigate, Outlet } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { accountHoldForProfile } from "../lib/accountStatus.js"
import { homeForRole } from "../lib/roles.js"
import AuthScreen from "./AuthScreen.jsx"
import PrimaryButton from "./PrimaryButton.jsx"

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
            <Link to={hold.setupPath}>Choose a password</Link>
          </p>
        ) : null}
        <PrimaryButton onClick={() => signOut()}>Sign out</PrimaryButton>
      </AuthScreen>
    )
  }
  if (!profile?.role) {
    return (
      <AuthScreen
        title="No role assigned"
        subtitle="An administrator needs to set this account as an admin, developer, or client before the workspace can open."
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
  const { ready, session, profile, profileIssue } = useAuth()
  if (!ready) return <AuthGate />
  if (session && !profileIssue && profile?.role && profile.status === "active") return <Navigate to={homeForRole(profile.role)} replace />
  if (session && !profileIssue && profile?.role && profile.status !== "active") return <Navigate to="/" replace />
  if (session && (profileIssue || !profile?.role)) return <Navigate to="/" replace />
  return children
}

export function RoleRedirect() {
  const { ready, session, profile } = useAuth()
  if (!ready) return <AuthGate />
  if (!session) return <Navigate to="/login" replace />
  return <Navigate to={homeForRole(profile?.role)} replace />
}

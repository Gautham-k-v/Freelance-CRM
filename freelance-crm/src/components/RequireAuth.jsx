import { Navigate, Outlet } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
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
  if ((profile?.role === "client" || profile?.role === "employer" || profile?.role === "developer") && profile.status === "inactive") {
    return (
      <AuthScreen
        title="Account inactive"
        subtitle="An administrator deactivated this login. Projects, messages, and payments are still stored."
      >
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
  if (session && !profileIssue && profile?.role) return <Navigate to={homeForRole(profile.role)} replace />
  if (session && (profileIssue || !profile?.role)) return <Navigate to="/" replace />
  return children
}

export function RoleRedirect() {
  const { ready, session, profile } = useAuth()
  if (!ready) return <AuthGate />
  if (!session) return <Navigate to="/login" replace />
  return <Navigate to={homeForRole(profile?.role)} replace />
}

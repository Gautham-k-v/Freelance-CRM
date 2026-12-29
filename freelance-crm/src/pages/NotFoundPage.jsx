import { Link } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import { AuthGate } from "../components/RequireAuth.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { homeForRole } from "../lib/roles.js"

export default function NotFoundPage() {
  const { ready, session, profile } = useAuth()
  usePageTitle("Page not found")

  if (!ready) return <AuthGate />

  const signedIn = Boolean(session && profile?.role)
  const returnTo = signedIn ? homeForRole(profile.role) : "/login"
  const actionLabel = signedIn ? "Return to workspace" : "Sign in"

  return (
    <AuthScreen
      title="Page not found"
      subtitle="This address is not a Freelance CRM page."
    >
      <p className="auth-status">
        Check the link, or continue from a known page.
      </p>
      <Link className="btn btn-primary" to={returnTo}>
        {actionLabel}
      </Link>
    </AuthScreen>
  )
}

import { Link, useLocation } from "react-router-dom"
import AuthScreen from "../components/AuthScreen.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { LOGIN_ROLES, loginPathForRole, roleLabel } from "../lib/roles.js"

export default function LoginChooserPage() {
  const location = useLocation()
  usePageTitle("Sign in")

  return (
    <AuthScreen
      title="Choose your sign-in page"
      subtitle="Admin, developer, client, and employer accounts each use a dedicated sign-in page."
    >
      {location.state?.reset ? (
        <p className="save-note" role="status">
          Password updated. Sign in with the new password.
        </p>
      ) : null}
      <nav className="login-role-list" aria-label="Role sign-in pages">
        {LOGIN_ROLES.map((role) => (
          <Link key={role} className="login-role-link" to={loginPathForRole(role)}>
            <strong>{roleLabel(role)} sign in</strong>
            <span>Open the {roleLabel(role).toLowerCase()} workspace</span>
          </Link>
        ))}
      </nav>
    </AuthScreen>
  )
}

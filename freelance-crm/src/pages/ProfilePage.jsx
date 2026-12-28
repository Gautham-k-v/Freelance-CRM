import { Link } from "react-router-dom"
import PageHeader from "../components/PageHeader.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { roleLabel } from "../lib/roles.js"
import { initials } from "../utils/format.js"

export default function ProfilePage() {
  const { profile } = useAuth()
  usePageTitle("My Profile")
  const name = profile?.full_name || profile?.email || "Admin"

  return (
    <div className="stack settings-layout">
      <PageHeader title="My Profile" subtitle="This is the signed-in Supabase account." />
      <section className="card card-pad profile-hero">
        <span className="avatar lg">{initials(name)}</span>
        <div className="profile-ident">
          <p className="profile-name">{name}</p>
          <p>{profile?.email}</p>
          <p>{roleLabel(profile?.role)}</p>
        </div>
        <Link className="btn btn-secondary" to="/settings">
          Edit account name
        </Link>
      </section>
    </div>
  )
}

import PageHeader from "../components/PageHeader.jsx"
import ChangePasswordForm from "../components/ChangePasswordForm.jsx"
import NotificationPreferences from "../components/NotificationPreferences.jsx"
import TimezoneSettings from "../components/TimezoneSettings.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { roleLabel } from "../lib/roles.js"

export default function AccountSecurityPage() {
  const { profile } = useAuth()
  usePageTitle("Account security")

  return (
    <div className="stack settings-layout">
      <PageHeader title="Account security" subtitle="Change the password for the signed-in account." />
      <section className="card card-pad stack">
        <h2>Signed-in account</h2>
        <p>
          {profile?.email} · {roleLabel(profile?.role)}
        </p>
        <ChangePasswordForm />
      </section>
      <TimezoneSettings />
      <NotificationPreferences />
    </div>
  )
}

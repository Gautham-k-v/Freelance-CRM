import PageHeader from "../components/PageHeader.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function EmployerHomePage() {
  const { profile } = useAuth()
  usePageTitle("Employer")

  return (
    <div className="stack">
      <PageHeader
        title={profile?.full_name || "Employer"}
        subtitle="You are signed in as an employer. A separate employer workspace is not built yet. An admin manages your company record."
      />
    </div>
  )
}

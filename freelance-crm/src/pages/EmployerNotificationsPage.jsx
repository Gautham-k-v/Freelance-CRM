import UnreadMessagesPage from "../components/UnreadMessagesPage.jsx"

export default function EmployerNotificationsPage() {
  return (
    <UnreadMessagesPage
      subtitle="Project messages and CRM activity for this company account. Each list is marked read on its own."
      projectPath={(projectId) => `/company/projects/${projectId}`}
    />
  )
}

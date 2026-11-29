import UnreadMessagesPage from "../../components/UnreadMessagesPage.jsx"

export default function ClientNotificationsPage() {
  return (
    <UnreadMessagesPage
      subtitle="Project messages and CRM activity for this account. Each list is marked read on its own."
      projectPath={(projectId) => `/portal/projects/${projectId}`}
    />
  )
}

import UnreadMessagesPage from "../components/UnreadMessagesPage.jsx"

export default function DeveloperNotificationsPage() {
  return (
    <UnreadMessagesPage
      subtitle="Project messages and CRM activity for work granted to this account. Each list is marked read on its own."
      projectPath={(projectId) => `/work?project=${encodeURIComponent(projectId)}`}
    />
  )
}

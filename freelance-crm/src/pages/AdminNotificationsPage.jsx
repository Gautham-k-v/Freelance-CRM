import UnreadMessagesPage from "../components/UnreadMessagesPage.jsx"

export default function AdminNotificationsPage() {
  return (
    <UnreadMessagesPage
      subtitle="Project messages and CRM activity are separate. Activity includes task, invoice, and payment alerts."
      projectPath={(projectId) => `/projects/${projectId}`}
    />
  )
}

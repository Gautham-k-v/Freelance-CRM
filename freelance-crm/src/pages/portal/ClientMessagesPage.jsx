import ConversationDesk from "../../components/ConversationDesk.jsx"
import EmptyState from "../../components/EmptyState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { useMyProjects } from "../../hooks/useMyProjects.js"

export default function ClientMessagesPage() {
  const projects = useMyProjects()
  usePageTitle("Messages")

  return (
    <div className="stack">
      <PageHeader
        title="Messages"
        subtitle="Each project has one conversation, shared with the admin and the developer assigned to that project."
      />
      {projects.status !== "ready" || projects.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No conversations" text="A project has to be shared with this account before its messages can open." />
        </div>
      ) : (
        <ConversationDesk projects={projects.rows} />
      )}
    </div>
  )
}

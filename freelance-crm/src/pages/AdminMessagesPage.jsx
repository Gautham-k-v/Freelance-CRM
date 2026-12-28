import ConversationDesk from "../components/ConversationDesk.jsx"
import EmptyState from "../components/EmptyState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { useMyProjects } from "../hooks/useMyProjects.js"

export default function AdminMessagesPage() {
  const projects = useMyProjects()
  usePageTitle("Messages")

  return (
    <div className="stack">
      <PageHeader
        title="Messages"
        subtitle="The same project conversations clients and developers use. Admins can open every project."
      />
      {projects.status === "loading" ? <LoadingState label="Loading conversations" /> : null}
      {projects.status === "unavailable" ? (
        <div className="card card-pad">
          <EmptyState title="Could not load conversations" text="Supabase did not return the project list." />
        </div>
      ) : null}
      {projects.status === "missing" || (projects.status === "ready" && projects.rows.length === 0) ? (
        <div className="card card-pad">
          <EmptyState title="No conversations yet" text="A conversation appears when a project exists." />
        </div>
      ) : null}
      {projects.status === "ready" && projects.rows.length > 0 ? <ConversationDesk projects={projects.rows} /> : null}
    </div>
  )
}
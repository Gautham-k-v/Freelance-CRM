import { useEffect, useState } from "react"
import { Link } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { unreadByProject } from "../lib/portalData.js"
import { projectName } from "../lib/projectFields.js"
import { supabase } from "../lib/supabase.js"

export default function AdminNotificationsPage() {
  const { session } = useAuth()
  const [items, setItems] = useState(null)
  usePageTitle("Notifications")

  useEffect(() => {
    let active = true
    unreadByProject(session?.user?.id).then(async (result) => {
      if (!active) return
      if (result.unavailable) {
        setItems({ status: "error", rows: [] })
        return
      }
      const ids = Object.keys(result.counts)
      if (ids.length === 0 || !supabase) {
        setItems({ status: "ready", rows: [] })
        return
      }
      const { data, error } = await supabase.from("projects").select("*").in("id", ids)
      if (!active) return
      if (error) {
        setItems({ status: "error", rows: [] })
        return
      }
      const rows = (data ?? [])
        .map((project) => ({
          project,
          count: result.counts[String(project.id)] || 0,
        }))
        .filter((item) => item.count > 0)
      setItems({ status: "ready", rows })
    })
    return () => {
      active = false
    }
  }, [session?.user?.id])

  return (
    <div className="stack">
      <PageHeader
        title="Notifications"
        subtitle="Unread project messages only. This page does not list tasks, invoices, payments, or other CRM alerts."
      />
      {!items ? <p>Checking unread project messages…</p> : null}
      {items?.status === "error" ? (
        <div className="card card-pad">
          <EmptyState title="Unread project messages could not be loaded" text="Supabase did not return the message read receipts for this account." />
        </div>
      ) : null}
      {items?.status === "ready" && items.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No unread project messages" text="When someone else sends a project message you have not opened, it will appear here." />
        </div>
      ) : null}
      {items?.status === "ready" && items.rows.length > 0 ? (
        <ul className="plain-list">
          {items.rows.map((item) => (
            <li key={item.project.id}>
              <Link to={`/projects/${item.project.id}`}>{projectName(item.project)}</Link>
              <span>{item.count} unread</span>
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  )
}

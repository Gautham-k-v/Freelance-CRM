import { useEffect, useState } from "react"
import { Link } from "react-router-dom"
import EmptyState from "../../components/EmptyState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import { useAuth } from "../../context/AuthContext.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { unreadByProject } from "../../lib/portalData.js"
import { projectName } from "../../lib/projectFields.js"
import { supabase } from "../../lib/supabase.js"

export default function ClientNotificationsPage() {
  const { session } = useAuth()
  const [items, setItems] = useState(null)
  usePageTitle("Notifications")

  useEffect(() => {
    let active = true
    unreadByProject(session?.user?.id).then(async (result) => {
      if (!active) return
      if (result.unavailable) {
        setItems({ unavailable: true, rows: [] })
        return
      }
      const ids = Object.keys(result.counts)
      if (ids.length === 0 || !supabase) {
        setItems({ unavailable: false, rows: [] })
        return
      }
      const { data } = await supabase.from("projects").select("*").in("id", ids)
      if (!active) return
      const rows = (data ?? []).map((project) => ({
        project,
        count: result.counts[String(project.id)] || 0,
      }))
      setItems({ unavailable: false, rows })
    })
    return () => {
      active = false
    }
  }, [session?.user?.id])

  return (
    <div className="stack">
      <PageHeader title="Notifications" subtitle="Unread project messages for this account. There is no separate notifications table." />
      {!items ? <p>Checking unread messages…</p> : null}
      {items?.unavailable ? (
        <div className="card card-pad">
          <EmptyState title="Notifications are not ready" text="Run supabase/client_portal.sql so read receipts can show which messages are still unread." />
        </div>
      ) : null}
      {items && !items.unavailable && items.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="You’re caught up" text="There are no unread project messages for this account." />
        </div>
      ) : null}
      {items?.rows.length ? (
        <ul className="plain-list">
          {items.rows.map((item) => (
            <li key={item.project.id}>
              <Link to={`/portal/projects/${item.project.id}`}>{projectName(item.project)}</Link>
              <span>{item.count} unread</span>
            </li>
          ))}
        </ul>
      ) : null}
    </div>
  )
}

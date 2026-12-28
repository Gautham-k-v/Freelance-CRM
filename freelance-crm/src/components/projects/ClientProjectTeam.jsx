import { useEffect, useState } from "react"
import { PROJECT_ROLES, labelFor } from "../../lib/developerValidation.js"
import LoadingState from "../LoadingState.jsx"
import { fetchClientProjectTeam } from "../../lib/portalData.js"

export default function ClientProjectTeam({ projectId }) {
  const [team, setTeam] = useState(null)

  useEffect(() => {
    let active = true
    fetchClientProjectTeam(projectId).then((result) => {
      if (active) setTeam(result)
    })
    return () => {
      active = false
    }
  }, [projectId])

  return (
    <section className="card card-pad stack">
      <h2>Developers</h2>
      {!team ? <LoadingState label="Loading assigned developers" /> : null}
      {team?.status === "error" ? (
        <p className="form-banner">Assigned developers could not be loaded. Run supabase/client_project_team.sql, then reload this page.</p>
      ) : null}
      {team?.status === "ready" && team.rows.length === 0 ? <p>No developers are assigned to this project.</p> : null}
      {team?.status === "ready" && team.rows.length > 0 ? (
        <ul className="plain-list">
          {team.rows.map((row) => (
            <li key={row.id}>
              <strong>{row.name || "Name unavailable"}</strong>
              <span>{labelFor(PROJECT_ROLES, row.role)}</span>
            </li>
          ))}
        </ul>
      ) : null}
    </section>
  )
}

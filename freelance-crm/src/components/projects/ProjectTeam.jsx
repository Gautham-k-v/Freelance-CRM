import { useEffect, useState } from "react"
import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import LoadingState from "../LoadingState.jsx"
import Modal from "../Modal.jsx"
import PrimaryButton from "../PrimaryButton.jsx"
import { assignDevelopersToProject, fetchDevelopers, fetchProjectTeam, removeDeveloperAssignment } from "../../lib/developersApi.js"
import { accountStatusLabel } from "../../lib/accountStatus.js"
import { PROJECT_ROLES, labelFor } from "../../lib/developerValidation.js"
import { useToast } from "../../context/ToastContext.jsx"
import { formatDate } from "../../utils/format.js"

export default function ProjectTeam({ projectId }) {
  const toast = useToast()
  const [team, setTeam] = useState(null)
  const [developers, setDevelopers] = useState(null)
  const [assigning, setAssigning] = useState(false)
  const [selected, setSelected] = useState([])
  const [projectRole, setProjectRole] = useState("frontend")
  const [responsibility, setResponsibility] = useState("")
  const [removing, setRemoving] = useState(null)
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")

  function reload() {
    fetchProjectTeam(projectId).then(setTeam)
  }

  useEffect(() => {
    let active = true
    fetchProjectTeam(projectId).then((result) => {
      if (active) setTeam(result)
    })
    return () => {
      active = false
    }
  }, [projectId])

  function openAssign() {
    setNotice("")
    setSelected([])
    setProjectRole("frontend")
    setResponsibility("")
    setAssigning(true)
    fetchDevelopers().then(setDevelopers)
  }

  function toggle(userId) {
    setSelected((current) => (current.includes(userId) ? current.filter((id) => id !== userId) : [...current, userId]))
  }

  async function assign(event) {
    event.preventDefault()
    if (saving) return
    if (!selected.length) {
      setNotice("Choose at least one developer.")
      return
    }
    setSaving(true)
    const message = await assignDevelopersToProject(projectId, selected, projectRole, responsibility)
    setSaving(false)
    if (message) {
      setNotice(message)
      return
    }
    setAssigning(false)
    setNotice("Developers assigned to this project.")
    toast.success("Developers assigned to this project.")
    reload()
  }

  async function remove() {
    if (!removing || saving) return
    setSaving(true)
    const message = await removeDeveloperAssignment(removing.id)
    setSaving(false)
    if (message) {
      setNotice(message)
      return
    }
    setRemoving(null)
    setNotice("Developer removed from this project. Their profile and the project were kept.")
    toast.success("Developer removed from this project. Their profile and the project were kept.")
    reload()
  }

  const rows = team?.rows || []
  const assignedIds = new Set(rows.map((row) => row.user_id))
  const available = (developers?.rows || []).filter((row) => row.user_id && !assignedIds.has(row.user_id))

  return (
    <section className="card card-pad stack">
      <div className="page-header">
        <div>
          <h2>Assigned developers</h2>
          <p>People stored in project assignments for this project.</p>
        </div>
        <div className="page-actions">
          <button type="button" className="btn btn-secondary" onClick={openAssign} disabled={!team?.connected}>
            Assign developer
          </button>
        </div>
      </div>
      {notice && !assigning && !removing ? <p className="form-banner">{notice}</p> : null}
      {!team ? <LoadingState label="Loading assigned developers" /> : null}
      {team && !team.connected ? (
        <ErrorState title="Assignments could not be loaded" text="The project assignment list did not load. Nothing was changed." />
      ) : null}
      {team?.connected && rows.length === 0 ? (
        <EmptyState title="No developers assigned" text="Assign a stored employee when you are ready. The project stays as it is." />
      ) : null}
      {rows.length > 0 ? (
        <ul className="plain-list">
          {rows.map((row) => {
            const profile = row.profile || {}
            const name = profile.full_name || "Unnamed developer"
            return (
              <li key={row.id}>
                <div>
                  <strong>{name}</strong>
                  <span>
                    {[
                      profile.email,
                      row.employee?.designation,
                      labelFor(PROJECT_ROLES, row.project_role),
                      row.responsibility,
                      profile.status && profile.status !== "active" ? accountStatusLabel(profile.status) : "",
                      row.assigned_at ? formatDate(row.assigned_at) : "",
                    ].filter(Boolean).join(" · ")}
                  </span>
                </div>
                <button type="button" className="btn btn-ghost" onClick={() => setRemoving(row)}>Remove</button>
              </li>
            )
          })}
        </ul>
      ) : null}
      {assigning ? (
        <Modal title="Assign developers" subtitle="Selected employees are added to this project. Their accounts are not changed." onClose={() => { if (!saving) setAssigning(false) }}>
          <form className="stack" onSubmit={assign}>
            {!developers ? <LoadingState label="Loading developers" /> : null}
            {developers && developers.status !== "ready" ? <p className="form-banner">{developers.message || "Developers could not be loaded."}</p> : null}
            {developers?.status === "ready" && available.length === 0 ? (
              <EmptyState
                title={(developers.rows || []).some((row) => row.user_id) ? "No developers left to assign" : "No employees stored"}
                text={(developers.rows || []).some((row) => row.user_id)
                  ? "Every stored employee is already assigned to this project."
                  : "Add an employee before assigning someone to this project."}
              />
            ) : null}
            {available.length > 0 ? (
              <div className="stack">
                {available.map((developer) => {
                  const profile = developer.profile || {}
                  const name = profile.full_name || profile.email || "Unnamed developer"
                  return (
                    <label key={developer.user_id} className="field">
                      <input
                        type="checkbox"
                        checked={selected.includes(developer.user_id)}
                        onChange={() => toggle(developer.user_id)}
                      />
                      {" "}
                      {name}
                      {profile.email ? ` · ${profile.email}` : ""}
                      {developer.designation ? ` · ${developer.designation}` : ""}
                      {profile.status && profile.status !== "active" ? ` · ${accountStatusLabel(profile.status)}` : ""}
                    </label>
                  )
                })}
              </div>
            ) : null}
            <div className="form-grid">
              <div className="field">
                <label htmlFor="team-role">Project role</label>
                <select id="team-role" value={projectRole} onChange={(event) => setProjectRole(event.target.value)}>
                  {PROJECT_ROLES.map(([value, label]) => (
                    <option key={value} value={value}>{label}</option>
                  ))}
                </select>
              </div>
              <div className="field">
                <label htmlFor="team-responsibility">Responsibility</label>
                <input id="team-responsibility" value={responsibility} onChange={(event) => setResponsibility(event.target.value)} />
              </div>
            </div>
            {notice && assigning ? <p className="form-banner">{notice}</p> : null}
            <div className="form-actions">
              <PrimaryButton type="submit" disabled={saving || available.length === 0}>{saving ? "Saving…" : "Assign selected"}</PrimaryButton>
              <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setAssigning(false)}>Cancel</button>
            </div>
          </form>
        </Modal>
      ) : null}
      {removing ? (
        <Modal title="Remove developer" subtitle="This removes the assignment only. The developer, project, and earlier work stay stored." onClose={() => { if (!saving) setRemoving(null) }}>
          <div className="form-actions">
            <PrimaryButton onClick={remove} disabled={saving}>{saving ? "Saving…" : "Remove"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setRemoving(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}

import { useEffect, useState } from "react"
import { useAuth } from "../context/AuthContext.jsx"
import { accountStatusError } from "../lib/accountStatus.js"
import { roleLabel } from "../lib/roles.js"
import { revokeProjectAccess } from "../lib/projectAccess.js"
import { supabase } from "../lib/supabase.js"
import Modal from "./Modal.jsx"
import PrimaryButton from "./PrimaryButton.jsx"

const RESOURCES = ["projects"]

function removesProjectMembership(role) {
  return !role || role === "client" || role === "developer"
}

function projectRemovalMessage(role) {
  if (role === "developer") {
    return "Project access was revoked. This developer was removed from the project team, and their tasks on this project are now unassigned. Their account and other projects were not changed."
  }
  if (role === "client") {
    return "Project access was revoked for this client. Their account and other projects were not changed."
  }
  if (role === "employer") {
    return "The project grant was removed. Employer portal access can remain through this project's employer association."
  }
  if (!role) {
    return "The project grant was removed, team membership was removed, and this person's tasks on the project were unassigned. Their account was not changed."
  }
  return "The project grant was removed. Team membership and the project's other associations were left in place."
}

function clientReassignMessage(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (/PGRST202|could not find the function|schema cache/i.test(text)) {
    return "Project client reassignment is not installed yet. Run supabase/local/reassign_project_client.sql in the local SQL Editor."
  }
  if (/active admin/i.test(text)) return "An active admin is required to reassign a project client."
  if (/not found/i.test(text)) return "That project was not found."
  if (/client account/i.test(text)) return "Choose a client account."
  return "The project client could not be reassigned."
}

export default function TeamAccess() {
  const { profile } = useAuth()
  const [people, setPeople] = useState([])
  const [grants, setGrants] = useState([])
  const [message, setMessage] = useState("")
  const [userId, setUserId] = useState("")
  const [resource, setResource] = useState("projects")
  const [recordId, setRecordId] = useState("")
  const [removingId, setRemovingId] = useState("")
  const [pendingDeveloperGrant, setPendingDeveloperGrant] = useState(null)
  const [granting, setGranting] = useState(false)

  async function refresh() {
    if (!supabase) return
    const [peopleResult, grantResult] = await Promise.all([
      supabase.from("profiles").select("id, full_name, email, role").order("created_at"),
      supabase.from("access_grants").select("id, user_id, resource, record_id").order("created_at", { ascending: false }),
    ])
    if (peopleResult.error || grantResult.error) {
      setMessage("Team records are not available yet. Run supabase/auth_access.sql, then reload this page.")
      return
    }
    setPeople(peopleResult.data ?? [])
    setGrants(grantResult.data ?? [])
    setUserId((current) => current || peopleResult.data?.find((person) => person.id !== profile.id)?.id || "")
  }

  useEffect(() => {
    if (!supabase) return undefined
    let active = true
    Promise.all([
      supabase.from("profiles").select("id, full_name, email, role").order("created_at"),
      supabase.from("access_grants").select("id, user_id, resource, record_id").order("created_at", { ascending: false }),
    ]).then(([peopleResult, grantResult]) => {
      if (!active) return
      if (peopleResult.error || grantResult.error) {
        setMessage("Team records are not available yet. Run supabase/auth_access.sql, then reload this page.")
        return
      }
      setPeople(peopleResult.data ?? [])
      setGrants(grantResult.data ?? [])
      setUserId((current) => current || peopleResult.data?.find((person) => person.id !== profile.id)?.id || "")
    })
    return () => {
      active = false
    }
  }, [profile?.id])

  async function changeRole(person, role) {
    if (person.id === profile.id) return
    const { error } = await supabase.from("profiles").update({ role: role || null }).eq("id", person.id)
    if (error) {
      setMessage(accountStatusError(error) || "The role was not changed.")
      return
    }
    setMessage("")
    setPeople((current) => current.map((item) => (item.id === person.id ? { ...item, role: role || null } : item)))
  }

  async function addGrant(event) {
    event.preventDefault()
    if (granting) return
    if (!userId || !recordId.trim()) {
      setMessage("Choose a person and enter the record id from the existing table.")
      return
    }
    const person = people.find((item) => item.id === userId)
    const projectClient = resource === "projects" && person?.role === "client"
    setGranting(true)
    setMessage("")
    if (projectClient) {
      const { error } = await supabase.rpc("reassign_project_client", {
        target_project_id: recordId.trim(),
        target_client_id: userId,
      })
      setGranting(false)
      if (error) {
        setMessage(clientReassignMessage(error))
        return
      }
      setRecordId("")
      setMessage("Access granted. This client is now the project client.")
      refresh()
      return
    }

    const { error } = await supabase.from("access_grants").insert({
      user_id: userId,
      resource,
      record_id: recordId.trim(),
    })
    setGranting(false)
    if (error) {
      const text = `${error.code || ""} ${error.message || ""}`
      setMessage(
        /clients and developers/i.test(text)
          ? "Project access can be granted only to a client or a developer."
          : "The grant was not saved. Admins can grant access only after the SQL script has been run.",
      )
      return
    }
    setRecordId("")
    setMessage("Access granted.")
    refresh()
  }

  function requestRemoval(grant) {
    if (!grant?.id || removingId) return
    const person = people.find((item) => item.id === grant.user_id)
    if (grant.resource === "projects" && person?.role === "developer") {
      setMessage("")
      setPendingDeveloperGrant(grant)
      return
    }
    removeGrant(grant)
  }

  async function removeGrant(grant) {
    if (!grant?.id || removingId) return
    setRemovingId(grant.id)
    if (grant.resource === "projects") {
      const person = people.find((item) => item.id === grant.user_id)
      const role = person?.role || ""
      const revoked = await revokeProjectAccess(grant.record_id, grant.user_id, removesProjectMembership(role))
      setRemovingId("")
      setPendingDeveloperGrant(null)
      if (!revoked.ok) {
        setMessage(revoked.message)
        return
      }
      setMessage(projectRemovalMessage(role))
      refresh()
      return
    }

    const { error } = await supabase.from("access_grants").delete().eq("id", grant.id)
    setRemovingId("")
    if (error) {
      setMessage("The grant was not removed.")
      return
    }
    setMessage("The grant was removed.")
    refresh()
  }

  return (
    <section className="card card-pad stack">
      <h2>Team access</h2>
      <p>Create the login in Supabase first. Then assign a role here. Your own role stays unchanged on this page.</p>
      {message ? <p className="form-banner">{message}</p> : null}
      <ul className="team-list">
        {people.map((person) => (
          <li key={person.id}>
            <div>
              <strong>{person.full_name || person.email}</strong>
              <span>{person.email}</span>
            </div>
            {person.id === profile.id ? (
              <span>{roleLabel(person.role)}</span>
            ) : (
              <select
                aria-label={`Role for ${person.email}`}
                value={person.role || ""}
                onChange={(event) => changeRole(person, event.target.value)}
              >
                <option value="">No role</option>
                <option value="admin">Admin</option>
                <option value="developer">Developer</option>
                <option value="client">Client</option>
                <option value="employer">Employer</option>
              </select>
            )}
          </li>
        ))}
      </ul>
      <form className="stack" onSubmit={addGrant}>
        <div className="field">
          <label htmlFor="grant-user">Person</label>
          <select id="grant-user" value={userId} onChange={(event) => setUserId(event.target.value)}>
            <option value="">Select a person</option>
            {people
              .filter((person) => person.id !== profile.id)
              .map((person) => (
                <option key={person.id} value={person.id}>
                  {person.full_name || person.email}
                </option>
              ))}
          </select>
        </div>
        <div className="field">
          <label htmlFor="grant-resource">Record type</label>
          <select id="grant-resource" value={resource} onChange={(event) => setResource(event.target.value)}>
            {RESOURCES.map((item) => (
              <option key={item} value={item}>
                {item}
              </option>
            ))}
          </select>
        </div>
        <div className="field">
          <label htmlFor="grant-record">Record id</label>
          <input id="grant-record" value={recordId} onChange={(event) => setRecordId(event.target.value)} />
        </div>
        <div className="form-actions">
          <PrimaryButton type="submit" disabled={granting}>
            {granting ? "Granting…" : "Grant access"}
          </PrimaryButton>
        </div>
      </form>
      <ul>
        {grants.map((grant) => {
          const person = people.find((item) => item.id === grant.user_id)
          return (
            <li key={grant.id} className="grant-row">
              <span>
                {person?.email || "Account"} · {grant.resource} · {grant.record_id}
              </span>
              <button type="button" className="btn btn-ghost" onClick={() => requestRemoval(grant)} disabled={Boolean(removingId)}>
                {removingId === grant.id ? "Removing…" : "Remove"}
              </button>
            </li>
          )
        })}
      </ul>
      {pendingDeveloperGrant ? (
        <Modal
          title="Revoke developer project access"
          subtitle="This change applies only to this project."
          onClose={() => { if (!removingId) setPendingDeveloperGrant(null) }}
        >
          <p>
            Project access will be revoked. Project team membership will be removed.
            Tasks assigned to that developer on this project will become unassigned.
            Their account and unrelated projects will remain unaffected.
          </p>
          <div className="form-actions">
            <PrimaryButton onClick={() => removeGrant(pendingDeveloperGrant)} disabled={Boolean(removingId)}>
              {removingId ? "Removing…" : "Revoke access"}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={Boolean(removingId)} onClick={() => setPendingDeveloperGrant(null)}>
              Cancel
            </button>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}

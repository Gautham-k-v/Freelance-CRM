import { useEffect, useState } from "react"
import { useAuth } from "../context/AuthContext.jsx"
import { roleLabel } from "../lib/roles.js"
import { rememberProjectMember } from "../lib/portalData.js"
import { supabase } from "../lib/supabase.js"
import PrimaryButton from "./PrimaryButton.jsx"

const RESOURCES = ["projects", "payments", "leads", "notes", "users"]

export default function TeamAccess() {
  const { profile } = useAuth()
  const [people, setPeople] = useState([])
  const [grants, setGrants] = useState([])
  const [message, setMessage] = useState("")
  const [userId, setUserId] = useState("")
  const [resource, setResource] = useState("projects")
  const [recordId, setRecordId] = useState("")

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
      setMessage("The role was not changed.")
      return
    }
    setMessage("")
    setPeople((current) => current.map((item) => (item.id === person.id ? { ...item, role: role || null } : item)))
  }

  async function addGrant(event) {
    event.preventDefault()
    if (!userId || !recordId.trim()) {
      setMessage("Choose a person and enter the record id from the existing table.")
      return
    }
    const { error } = await supabase.from("access_grants").insert({
      user_id: userId,
      resource,
      record_id: recordId.trim(),
    })
    if (error) {
      setMessage("The grant was not saved. Admins can grant access only after the SQL script has been run.")
      return
    }
    setRecordId("")
    const person = people.find((item) => item.id === userId)
    const extra = resource === "projects" ? await rememberProjectMember(userId, person?.role, recordId.trim()) : ""
    setMessage(extra || "Access granted. That person can now open this record, and nobody else can.")
    refresh()
  }

  async function removeGrant(id) {
    const { error } = await supabase.from("access_grants").delete().eq("id", id)
    if (error) {
      setMessage("The grant was not removed.")
      return
    }
    setGrants((current) => current.filter((grant) => grant.id !== id))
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
        <PrimaryButton type="submit">Grant access</PrimaryButton>
      </form>
      <ul>
        {grants.map((grant) => {
          const person = people.find((item) => item.id === grant.user_id)
          return (
            <li key={grant.id} className="grant-row">
              <span>
                {person?.email || "Account"} · {grant.resource} · {grant.record_id}
              </span>
              <button type="button" className="btn btn-ghost" onClick={() => removeGrant(grant.id)}>
                Remove
              </button>
            </li>
          )
        })}
      </ul>
    </section>
  )
}

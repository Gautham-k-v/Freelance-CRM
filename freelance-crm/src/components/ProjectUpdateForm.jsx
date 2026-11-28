import { useState } from "react"
import { supabase } from "../lib/supabase.js"
import PrimaryButton from "./PrimaryButton.jsx"

export function ProjectUpdateForm({ projectRef, onSaved }) {
  const [body, setBody] = useState("")
  const [notice, setNotice] = useState("")
  const [busy, setBusy] = useState(false)

  async function submit(event) {
    event.preventDefault()
    const text = body.trim()
    if (!text || !supabase) return
    setBusy(true)
    const { error } = await supabase.from("project_updates").insert({ project_ref: String(projectRef), body: text })
    setBusy(false)
    if (error) {
      setNotice(
        error.code === "PGRST205"
          ? "Project updates are not set up yet. Run supabase/client_portal.sql."
          : "The update was not saved. Admins and assigned developers can post updates.",
      )
      return
    }
    setBody("")
    setNotice("Update posted.")
    onSaved?.()
  }

  return (
    <form className="card card-pad stack" onSubmit={submit}>
      <h2>Post an update</h2>
      <p className="stat-hint">Clients can read this. They cannot post project updates.</p>
      {notice ? <p className="form-banner">{notice}</p> : null}
      <div className="field">
        <label htmlFor={`update-${projectRef}`}>Update</label>
        <textarea id={`update-${projectRef}`} value={body} maxLength={2000} onChange={(event) => setBody(event.target.value)} />
      </div>
      <PrimaryButton type="submit" disabled={busy || !body.trim()}>
        {busy ? "Posting…" : "Post update"}
      </PrimaryButton>
    </form>
  )
}

export function MilestoneForm({ projectRef, onSaved }) {
  const [title, setTitle] = useState("")
  const [status, setStatus] = useState("pending")
  const [notice, setNotice] = useState("")
  const [busy, setBusy] = useState(false)

  async function submit(event) {
    event.preventDefault()
    const text = title.trim()
    if (!text || !supabase) return
    setBusy(true)
    const { error } = await supabase.from("project_milestones").insert({
      project_ref: String(projectRef),
      title: text,
      status,
      completed_at: status === "done" ? new Date().toISOString() : null,
    })
    setBusy(false)
    if (error) {
      setNotice(
        error.code === "PGRST205"
          ? "Milestones are not set up yet. Run supabase/client_portal.sql."
          : "The milestone was not saved. Admins and assigned developers can add milestones.",
      )
      return
    }
    setTitle("")
    setStatus("pending")
    setNotice("Milestone saved.")
    onSaved?.()
  }

  return (
    <form className="card card-pad stack" onSubmit={submit}>
      <h2>Add a milestone</h2>
      <p className="stat-hint">Only milestones saved here appear on the timeline. Stages are not marked complete automatically.</p>
      {notice ? <p className="form-banner">{notice}</p> : null}
      <div className="field">
        <label htmlFor={`milestone-${projectRef}`}>Title</label>
        <input id={`milestone-${projectRef}`} value={title} maxLength={160} onChange={(event) => setTitle(event.target.value)} />
      </div>
      <div className="field">
        <label htmlFor={`milestone-status-${projectRef}`}>Status</label>
        <select id={`milestone-status-${projectRef}`} value={status} onChange={(event) => setStatus(event.target.value)}>
          <option value="pending">Pending</option>
          <option value="in_progress">In progress</option>
          <option value="done">Done</option>
        </select>
      </div>
      <PrimaryButton type="submit" disabled={busy || !title.trim()}>
        {busy ? "Saving…" : "Save milestone"}
      </PrimaryButton>
    </form>
  )
}

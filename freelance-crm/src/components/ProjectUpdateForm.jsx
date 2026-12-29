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
    if (!text || !supabase || busy) {
      if (!text) setNotice("An update is required.")
      return
    }
    setBusy(true)
    const { data: userData } = await supabase.auth.getUser()
    const authorId = userData.user?.id
    if (!authorId) {
      setBusy(false)
      setNotice("Sign in before posting an update.")
      return
    }
    const { data, error } = await supabase
      .from("project_updates")
      .insert({ project_ref: String(projectRef), body: text, author_id: authorId })
      .select("id")
    setBusy(false)
    if (error || !data?.length) {
      setNotice(writeProblem(error, "The update was not saved. Admins and assigned developers can post updates."))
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
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={busy || !body.trim()}>
          {busy ? "Posting…" : "Post update"}
        </PrimaryButton>
      </div>
    </form>
  )
}

export function MilestoneForm({ projectRef, milestone, onSaved, onCancel }) {
  const [title, setTitle] = useState(milestone?.title || "")
  const [detail, setDetail] = useState(milestone?.detail || "")
  const [status, setStatus] = useState(milestone?.status || "pending")
  const [notice, setNotice] = useState("")
  const [busy, setBusy] = useState(false)
  const editing = Boolean(milestone?.id)

  async function submit(event) {
    event.preventDefault()
    const text = title.trim()
    if (!text || !supabase || busy) {
      if (!text) setNotice("Title is required.")
      return
    }
    setBusy(true)
    const payload = {
      title: text,
      detail: detail.trim() || null,
      status,
      completed_at: completionTime(status, milestone),
    }
    const query = editing
      ? supabase.from("project_milestones").update(payload).eq("id", milestone.id).select("id")
      : supabase.from("project_milestones").insert({ ...payload, project_ref: String(projectRef) }).select("id")
    const { data, error } = await query
    setBusy(false)
    if (error || !data?.length) {
      setNotice(writeProblem(error, "The milestone was not saved. Admins and assigned developers can change milestones."))
      return
    }
    if (!editing) {
      setTitle("")
      setDetail("")
      setStatus("pending")
    }
    setNotice(editing ? "Milestone updated." : "Milestone saved.")
    onSaved?.(editing ? { ...(milestone || {}), title: text, detail: payload.detail, status, completed_at: payload.completed_at } : null)
  }

  return (
    <form className="card card-pad stack" onSubmit={submit}>
      <h2>{editing ? "Edit milestone" : "Add a milestone"}</h2>
      <p className="stat-hint">Only milestones saved here appear on the timeline. Stages are not marked complete automatically.</p>
      {notice ? <p className="form-banner">{notice}</p> : null}
      <div className="field">
        <label htmlFor={`milestone-${projectRef}`}>Title</label>
        <input id={`milestone-${projectRef}`} value={title} maxLength={160} onChange={(event) => setTitle(event.target.value)} />
      </div>
      <div className="field">
        <label htmlFor={`milestone-detail-${projectRef}`}>Details</label>
        <textarea id={`milestone-detail-${projectRef}`} value={detail} maxLength={2000} onChange={(event) => setDetail(event.target.value)} />
      </div>
      <div className="field">
        <label htmlFor={`milestone-status-${projectRef}`}>Status</label>
        <select id={`milestone-status-${projectRef}`} value={status} onChange={(event) => setStatus(event.target.value)}>
          <option value="pending">Pending</option>
          <option value="in_progress">In progress</option>
          <option value="done">Done</option>
        </select>
      </div>
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={busy || !title.trim()}>
          {busy ? "Saving…" : editing ? "Save changes" : "Save milestone"}
        </PrimaryButton>
        {editing ? (
          <button type="button" className="btn btn-secondary" disabled={busy} onClick={onCancel}>
            Cancel
          </button>
        ) : null}
      </div>
    </form>
  )
}

function completionTime(status, milestone) {
  if (status !== "done") return null
  if (milestone?.status === "done" && milestone.completed_at) return milestone.completed_at
  return new Date().toISOString()
}

function writeProblem(error, fallback) {
  if (error?.code === "PGRST205" || error?.code === "42P01") return "Milestones and updates are not set up yet."
  if (/too many project updates/i.test(error?.message || "")) return "Too many project updates were posted. Try again later."
  return fallback
}

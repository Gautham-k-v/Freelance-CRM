import { useEffect, useRef, useState } from "react"
import {
  PUBLIC_MILESTONE_TITLE_MAX,
  PUBLIC_UPDATE_BODY_MAX,
  publishProjectMilestone,
  publishProjectUpdate,
  readProjectPublicContent,
  unpublishProjectMilestone,
  unpublishProjectUpdate,
  validatePublicMilestoneTitle,
  validatePublicUpdateBody,
} from "../../lib/projectTrackingApi.js"
import LoadingState from "../LoadingState.jsx"

function emptyDrafts(rows) {
  return Object.fromEntries((rows || []).map((row) => [row.item_id, row.public_text || ""]))
}

export default function ProjectTrackingContent({ projectId, disabled = false }) {
  const [milestones, setMilestones] = useState([])
  const [updates, setUpdates] = useState([])
  const [milestoneDrafts, setMilestoneDrafts] = useState({})
  const [updateDrafts, setUpdateDrafts] = useState({})
  const [loadState, setLoadState] = useState("loading")
  const [notice, setNotice] = useState("")
  const [busyId, setBusyId] = useState("")
  const requestId = useRef(0)
  const busyLock = useRef(false)
  const projectIdRef = useRef(projectId)

  async function loadContent(targetId) {
    const current = ++requestId.current
    const result = await readProjectPublicContent(targetId)
    if (current !== requestId.current || String(targetId) !== String(projectIdRef.current)) return
    if (!result.ok) {
      setLoadState("error")
      setNotice(result.message)
      return
    }
    setMilestones(result.milestones)
    setUpdates(result.updates)
    setMilestoneDrafts(emptyDrafts(result.milestones))
    setUpdateDrafts(emptyDrafts(result.updates))
    setLoadState("ready")
    setNotice("")
  }

  useEffect(() => {
    projectIdRef.current = projectId
  }, [projectId])

  useEffect(() => {
    let active = true
    readProjectPublicContent(projectId).then((result) => {
      if (!active) return
      if (!result.ok) {
        setLoadState("error")
        setNotice(result.message)
        return
      }
      setMilestones(result.milestones)
      setUpdates(result.updates)
      setMilestoneDrafts(emptyDrafts(result.milestones))
      setUpdateDrafts(emptyDrafts(result.updates))
      setLoadState("ready")
    })
    return () => {
      active = false
      requestId.current += 1
    }
  }, [projectId])

  async function publishMilestone(item) {
    if (busyLock.current || disabled) return
    const title = String(milestoneDrafts[item.item_id] || "").trim()
    const error = validatePublicMilestoneTitle(title)
    if (error) {
      setNotice(error)
      return
    }
    const confirmed = { projectId, itemId: item.item_id, publicText: title }
    busyLock.current = true
    setBusyId(item.item_id)
    setNotice("")
    const result = await publishProjectMilestone(confirmed.projectId, confirmed.itemId, confirmed.publicText)
    if (String(confirmed.projectId) !== String(projectIdRef.current)) {
      busyLock.current = false
      setBusyId("")
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      busyLock.current = false
      setBusyId("")
      return
    }
    await loadContent(confirmed.projectId)
    busyLock.current = false
    setBusyId("")
  }

  async function unpublishMilestone(item) {
    if (busyLock.current || disabled) return
    const confirmed = { projectId, itemId: item.item_id }
    busyLock.current = true
    setBusyId(item.item_id)
    setNotice("")
    const result = await unpublishProjectMilestone(confirmed.projectId, confirmed.itemId)
    if (String(confirmed.projectId) !== String(projectIdRef.current)) {
      busyLock.current = false
      setBusyId("")
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      busyLock.current = false
      setBusyId("")
      return
    }
    await loadContent(confirmed.projectId)
    busyLock.current = false
    setBusyId("")
  }

  async function publishUpdate(item) {
    if (busyLock.current || disabled) return
    const body = String(updateDrafts[item.item_id] || "").trim()
    const error = validatePublicUpdateBody(body)
    if (error) {
      setNotice(error)
      return
    }
    const confirmed = { projectId, itemId: item.item_id, publicText: body }
    busyLock.current = true
    setBusyId(item.item_id)
    setNotice("")
    const result = await publishProjectUpdate(confirmed.projectId, confirmed.itemId, confirmed.publicText)
    if (String(confirmed.projectId) !== String(projectIdRef.current)) {
      busyLock.current = false
      setBusyId("")
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      busyLock.current = false
      setBusyId("")
      return
    }
    await loadContent(confirmed.projectId)
    busyLock.current = false
    setBusyId("")
  }

  async function unpublishUpdate(item) {
    if (busyLock.current || disabled) return
    const confirmed = { projectId, itemId: item.item_id }
    busyLock.current = true
    setBusyId(item.item_id)
    setNotice("")
    const result = await unpublishProjectUpdate(confirmed.projectId, confirmed.itemId)
    if (String(confirmed.projectId) !== String(projectIdRef.current)) {
      busyLock.current = false
      setBusyId("")
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      busyLock.current = false
      setBusyId("")
      return
    }
    await loadContent(confirmed.projectId)
    busyLock.current = false
    setBusyId("")
  }

  const approvedMilestones = milestones.filter((item) => item.is_public).length
  const approvedUpdates = updates.filter((item) => item.is_public).length

  return (
    <>
      <details className="tracking-section" open>
        <summary>Public milestones</summary>
        {loadState === "loading" ? <LoadingState label="Loading public milestones" /> : null}
        {notice ? <p className="form-banner">{notice}</p> : null}
        {loadState === "ready" && milestones.length === 0 ? (
          <p>This project has no milestones to approve for public tracking.</p>
        ) : null}
        {approvedMilestones > 50 ? (
          <p className="stat-hint">
            {approvedMilestones} milestones are approved. The public response includes at most 50, ordered by position, creation time, and public title.
          </p>
        ) : (
          <p className="stat-hint">The public response includes at most 50 approved milestones.</p>
        )}
        <ul className="record-list">
          {milestones.map((item) => (
            <li key={item.item_id} className="stack">
              <p><strong>Internal title:</strong> {item.internal_label}</p>
              <p>{item.is_public ? "Public" : "Private"}</p>
              <div className="field">
                <label htmlFor={`public-milestone-${item.item_id}`}>Public milestone title</label>
                <input
                  id={`public-milestone-${item.item_id}`}
                  value={milestoneDrafts[item.item_id] ?? ""}
                  maxLength={PUBLIC_MILESTONE_TITLE_MAX}
                  onChange={(event) => setMilestoneDrafts((current) => ({ ...current, [item.item_id]: event.target.value }))}
                  autoComplete="off"
                />
                <p className="stat-hint">{String(milestoneDrafts[item.item_id] || "").trim().length} / {PUBLIC_MILESTONE_TITLE_MAX}</p>
              </div>
              <div className="form-actions tracking-actions">
                {item.is_public ? (
                  <button type="button" className="btn btn-secondary" disabled={disabled || Boolean(busyId)} onClick={() => unpublishMilestone(item)}>
                    Unpublish milestone
                  </button>
                ) : (
                  <button type="button" className="btn btn-primary" disabled={disabled || Boolean(busyId)} onClick={() => publishMilestone(item)}>
                    Publish milestone
                  </button>
                )}
              </div>
            </li>
          ))}
        </ul>
      </details>

      <details className="tracking-section" open>
        <summary>Public updates</summary>
        {loadState === "ready" && updates.length === 0 ? (
          <p>This project has no updates to approve for public tracking.</p>
        ) : null}
        {approvedUpdates > 20 ? (
          <p className="stat-hint">
            {approvedUpdates} updates are approved. The public response includes at most 20, newest first.
          </p>
        ) : (
          <p className="stat-hint">The public response includes at most 20 approved updates, newest first.</p>
        )}
        <ul className="record-list">
          {updates.map((item) => (
            <li key={item.item_id} className="stack">
              <p><strong>Internal update:</strong> {item.internal_label}</p>
              <p>{item.is_public ? "Public" : "Private"}</p>
              <div className="field">
                <label htmlFor={`public-update-${item.item_id}`}>Public update</label>
                <textarea
                  id={`public-update-${item.item_id}`}
                  value={updateDrafts[item.item_id] ?? ""}
                  maxLength={PUBLIC_UPDATE_BODY_MAX}
                  onChange={(event) => setUpdateDrafts((current) => ({ ...current, [item.item_id]: event.target.value }))}
                />
                <p className="stat-hint">{String(updateDrafts[item.item_id] || "").trim().length} / {PUBLIC_UPDATE_BODY_MAX}</p>
              </div>
              <div className="form-actions tracking-actions">
                {item.is_public ? (
                  <button type="button" className="btn btn-secondary" disabled={disabled || Boolean(busyId)} onClick={() => unpublishUpdate(item)}>
                    Unpublish update
                  </button>
                ) : (
                  <button type="button" className="btn btn-primary" disabled={disabled || Boolean(busyId)} onClick={() => publishUpdate(item)}>
                    Publish update
                  </button>
                )}
              </div>
            </li>
          ))}
        </ul>
      </details>
    </>
  )
}

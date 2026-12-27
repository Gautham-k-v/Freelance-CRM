import { useEffect, useRef, useState } from "react"
import Modal from "../Modal.jsx"
import {
  PUBLIC_STATUSES,
  PUBLIC_TITLE_MAX,
  readProjectPublicProfile,
  saveProjectPublicProfile,
  setProjectPublicSharing,
  validatePublicStatus,
  validatePublicTitle,
} from "../../lib/projectTrackingApi.js"

const STATUS_LABELS = {
  planning: "Planning",
  in_progress: "In progress",
  on_hold: "On hold",
  completed: "Completed",
  cancelled: "Cancelled",
}

function draftFromProfile(profile) {
  return {
    publicTitle: profile?.public_title ?? "",
    publicStatus: profile?.public_status ?? "",
    showProgress: Boolean(profile?.show_progress),
    showDeadline: Boolean(profile?.show_deadline),
  }
}

function draftsEqual(left, right) {
  return left.publicTitle === right.publicTitle
    && left.publicStatus === right.publicStatus
    && left.showProgress === right.showProgress
    && left.showDeadline === right.showDeadline
}

export default function ProjectTrackingPanel({ projectId }) {
  const [profile, setProfile] = useState(null)
  const [draft, setDraft] = useState(draftFromProfile(null))
  const [savedDraft, setSavedDraft] = useState(draftFromProfile(null))
  const [loadState, setLoadState] = useState("loading")
  const [loadError, setLoadError] = useState("")
  const [fieldErrors, setFieldErrors] = useState({})
  const [notice, setNotice] = useState("")
  const [success, setSuccess] = useState("")
  const [saving, setSaving] = useState(false)
  const [sharingBusy, setSharingBusy] = useState(false)
  const [confirmDisable, setConfirmDisable] = useState(null)
  const requestId = useRef(0)
  const savingLock = useRef(false)
  const sharingLock = useRef(false)
  const dirty = !draftsEqual(draft, savedDraft)

  async function loadProfile(targetId, preserveDraft = false) {
    const current = ++requestId.current
    const result = await readProjectPublicProfile(targetId)
    if (current !== requestId.current) return
    if (!result.ok) {
      setLoadState("error")
      setLoadError(result.message)
      return
    }
    const nextDraft = draftFromProfile(result.profile)
    setProfile(result.profile)
    setSavedDraft(nextDraft)
    if (!preserveDraft) setDraft(nextDraft)
    setLoadError("")
    setLoadState("ready")
  }

  useEffect(() => {
    let active = true
    readProjectPublicProfile(projectId).then((result) => {
      if (!active) return
      if (!result.ok) {
        setLoadState("error")
        setLoadError(result.message)
        return
      }
      const nextDraft = draftFromProfile(result.profile)
      setProfile(result.profile)
      setSavedDraft(nextDraft)
      setDraft(nextDraft)
      setLoadError("")
      setLoadState("ready")
    })
    return () => {
      active = false
      requestId.current += 1
    }
  }, [projectId])

  function updateDraft(key, value) {
    setDraft((current) => ({ ...current, [key]: value }))
    setSuccess("")
  }

  async function saveConfiguration(event) {
    event.preventDefault()
    if (savingLock.current || sharingLock.current) return
    const titleRequired = Boolean(profile?.sharing_enabled)
    const errors = {
      publicTitle: validatePublicTitle(draft.publicTitle, { required: titleRequired }),
      publicStatus: validatePublicStatus(draft.publicStatus),
    }
    setFieldErrors(errors)
    if (errors.publicTitle || errors.publicStatus) return
    savingLock.current = true
    setSaving(true)
    setNotice("")
    setSuccess("")
    const openedProjectId = projectId
    const result = await saveProjectPublicProfile(openedProjectId, {
      publicTitle: draft.publicTitle.trim(),
      publicStatus: draft.publicStatus,
      showProgress: draft.showProgress,
      showDeadline: draft.showDeadline,
    }, profile?.updated_at ?? null)
    if (openedProjectId !== projectId) {
      savingLock.current = false
      setSaving(false)
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      if (result.stale) await loadProfile(openedProjectId, true)
      savingLock.current = false
      setSaving(false)
      return
    }
    await loadProfile(openedProjectId)
    setSuccess("Public configuration saved.")
    savingLock.current = false
    setSaving(false)
  }

  async function enableSharing() {
    if (sharingLock.current || savingLock.current) return
    const titleError = validatePublicTitle(draft.publicTitle, { required: true })
    if (titleError || dirty) {
      setNotice(dirty ? "Save the public configuration before enabling sharing." : titleError)
      return
    }
    sharingLock.current = true
    setSharingBusy(true)
    setNotice("")
    setSuccess("")
    const openedProjectId = projectId
    const expectedSharing = Boolean(profile?.sharing_enabled)
    const result = await setProjectPublicSharing(openedProjectId, true, expectedSharing)
    if (openedProjectId !== projectId) {
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      if (result.stale) await loadProfile(openedProjectId, true)
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    await loadProfile(openedProjectId)
    setSuccess("Sharing is enabled. Generate a tracking link separately when you are ready to share access.")
    sharingLock.current = false
    setSharingBusy(false)
  }

  function askDisableSharing() {
    setConfirmDisable({
      projectId,
      expectedSharingEnabled: Boolean(profile?.sharing_enabled),
    })
  }

  async function disableSharing() {
    const confirmed = confirmDisable
    if (!confirmed || sharingLock.current || savingLock.current) return
    if (String(confirmed.projectId) !== String(projectId)) {
      setConfirmDisable(null)
      setNotice("The project changed. Review sharing again before disabling it.")
      return
    }
    sharingLock.current = true
    setSharingBusy(true)
    setNotice("")
    setSuccess("")
    const result = await setProjectPublicSharing(confirmed.projectId, false, confirmed.expectedSharingEnabled)
    setConfirmDisable(null)
    if (String(confirmed.projectId) !== String(projectId)) {
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      if (result.stale) await loadProfile(confirmed.projectId, true)
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    await loadProfile(confirmed.projectId)
    setSuccess("Sharing is disabled. Existing tracking links were revoked.")
    sharingLock.current = false
    setSharingBusy(false)
  }

  if (loadState === "loading") {
    return (
      <section className="card card-pad stack tracking-panel">
        <h2>Public project tracking</h2>
        <p>Loading public tracking settings…</p>
      </section>
    )
  }

  if (loadState === "error") {
    return (
      <section className="card card-pad stack tracking-panel">
        <h2>Public project tracking</h2>
        <p className="form-banner">{loadError || "Public tracking settings could not be loaded."}</p>
        <button
          type="button"
          className="btn btn-secondary"
          onClick={() => {
            setLoadState("loading")
            setLoadError("")
            loadProfile(projectId)
          }}
        >
          Retry
        </button>
      </section>
    )
  }

  const sharingEnabled = Boolean(profile?.sharing_enabled)
  const titleCount = draft.publicTitle.trim().length

  return (
    <section className="card card-pad stack tracking-panel">
      <div className="tracking-heading">
        <div>
          <h2>Public project tracking</h2>
          <p className="stat-hint">
            These public fields are separate from the internal project name, status, and description.
          </p>
        </div>
        <p className={sharingEnabled ? "save-note" : "stat-hint"}>
          Sharing is {sharingEnabled ? "enabled" : "disabled"}.
        </p>
      </div>

      {notice ? <p className="form-banner">{notice}</p> : null}
      {success ? <p className="save-note">{success}</p> : null}
      {dirty ? <p className="stat-hint">You have unsaved public configuration changes.</p> : null}

      <details className="tracking-section" open>
        <summary>Public configuration</summary>
        <form className="stack" onSubmit={saveConfiguration}>
          <div className={`field${fieldErrors.publicTitle ? " has-error" : ""}`}>
            <label htmlFor="public-project-title">Public project title</label>
            <input
              id="public-project-title"
              value={draft.publicTitle}
              maxLength={PUBLIC_TITLE_MAX}
              onChange={(event) => updateDraft("publicTitle", event.target.value)}
              autoComplete="off"
            />
            <p className="stat-hint">{titleCount} / {PUBLIC_TITLE_MAX}</p>
            {fieldErrors.publicTitle ? <p className="field-error">{fieldErrors.publicTitle}</p> : null}
          </div>
          <div className={`field${fieldErrors.publicStatus ? " has-error" : ""}`}>
            <label htmlFor="public-project-status">Public status</label>
            <select
              id="public-project-status"
              value={draft.publicStatus}
              onChange={(event) => updateDraft("publicStatus", event.target.value)}
            >
              <option value="">Not set</option>
              {PUBLIC_STATUSES.map((status) => (
                <option key={status} value={status}>{STATUS_LABELS[status]}</option>
              ))}
            </select>
            {fieldErrors.publicStatus ? <p className="field-error">{fieldErrors.publicStatus}</p> : null}
          </div>
          <label className="tracking-check">
            <input
              type="checkbox"
              checked={draft.showProgress}
              onChange={(event) => updateDraft("showProgress", event.target.checked)}
            />
            Show progress on the public page
          </label>
          <label className="tracking-check">
            <input
              type="checkbox"
              checked={draft.showDeadline}
              onChange={(event) => updateDraft("showDeadline", event.target.checked)}
            />
            Show estimated completion date on the public page
          </label>
          <div className="form-actions tracking-actions">
            <button type="submit" className="btn btn-primary" disabled={saving || sharingBusy || !dirty}>
              {saving ? "Saving…" : "Save public configuration"}
            </button>
          </div>
        </form>
      </details>

      <details className="tracking-section" open>
        <summary>Sharing</summary>
        <p>
          Anyone possessing a valid tracking link can view the approved public information without signing in.
        </p>
        <p className="stat-hint">
          Enabling sharing does not generate a tracking link. A link must be created separately.
        </p>
        <div className="form-actions tracking-actions">
          {sharingEnabled ? (
            <button type="button" className="btn btn-danger" onClick={askDisableSharing} disabled={saving || sharingBusy}>
              Disable sharing
            </button>
          ) : (
            <button type="button" className="btn btn-primary" onClick={enableSharing} disabled={saving || sharingBusy}>
              {sharingBusy ? "Enabling…" : "Enable sharing"}
            </button>
          )}
        </div>
      </details>

      {confirmDisable ? (
        <Modal
          title="Disable public sharing?"
          subtitle="Existing usable tracking links will be revoked."
          onClose={() => !sharingBusy && setConfirmDisable(null)}
        >
          <div className="stack">
            <p>Visitors will lose access on subsequent requests.</p>
            <p>Re-enabling sharing will not reactivate old links. A new tracking link must be generated.</p>
            <div className="form-actions tracking-actions">
              <button type="button" className="btn btn-secondary" onClick={() => setConfirmDisable(null)} disabled={sharingBusy}>
                Cancel
              </button>
              <button type="button" className="btn btn-danger" onClick={disableSharing} disabled={sharingBusy}>
                {sharingBusy ? "Disabling…" : "Confirm disable sharing"}
              </button>
            </div>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}

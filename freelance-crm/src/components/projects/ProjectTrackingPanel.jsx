import { useEffect, useRef, useState } from "react"
import { useAuth } from "../../context/AuthContext.jsx"
import { copyText } from "../../lib/clipboard.js"
import {
  PUBLIC_STATUSES,
  PUBLIC_TITLE_MAX,
  TRACKING_EXPIRY_DEFAULT,
  TRACKING_EXPIRY_PRESETS,
  generateProjectTrackingLink,
  readProjectPublicProfile,
  readProjectTrackingLinkStatus,
  revokeProjectTrackingLink,
  previewProjectPublicTracking,
  rotateProjectTrackingLink,
  saveProjectPublicProfile,
  setProjectPublicSharing,
  validateExpiryDays,
  validatePublicStatus,
  validatePublicTitle,
} from "../../lib/projectTrackingApi.js"
import { currentTrackingUrl } from "../../lib/projectTrackingUrl.js"
import { formatDateTime } from "../../utils/format.js"
import LoadingState from "../LoadingState.jsx"
import Modal from "../Modal.jsx"
import ProjectTrackingContent from "./ProjectTrackingContent.jsx"
import PublicProjectTrackingView from "./PublicProjectTrackingView.jsx"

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

function currentUnrevokedLink(links) {
  return (links || []).find((link) => !link.revoked_at) || null
}

function linkStatusLabel(sharingEnabled, links) {
  if (!sharingEnabled) return "Sharing disabled"
  const current = currentUnrevokedLink(links)
  if (!links?.length) return "No link generated"
  if (current?.usable) return "Active"
  if (current && !current.usable) return "Expired"
  if (links[0]?.revoked_at) return "Revoked"
  return "No link generated"
}

function administratorReady(session, profile) {
  return Boolean(session && profile?.role === "admin" && profile?.status === "active")
}

export default function ProjectTrackingPanel({ projectId }) {
  const { session, profile: account } = useAuth()
  const authorized = administratorReady(session, account)
  const [profile, setProfile] = useState(null)
  const [draft, setDraft] = useState(draftFromProfile(null))
  const [savedDraft, setSavedDraft] = useState(draftFromProfile(null))
  const [links, setLinks] = useState([])
  const [loadState, setLoadState] = useState("loading")
  const [loadError, setLoadError] = useState("")
  const [fieldErrors, setFieldErrors] = useState({})
  const [notice, setNotice] = useState("")
  const [success, setSuccess] = useState("")
  const [saving, setSaving] = useState(false)
  const [sharingBusy, setSharingBusy] = useState(false)
  const [linkBusy, setLinkBusy] = useState(false)
  const [confirmDisable, setConfirmDisable] = useState(null)
  const [confirmRotate, setConfirmRotate] = useState(null)
  const [confirmRevoke, setConfirmRevoke] = useState(null)
  const [expiryDays, setExpiryDays] = useState(String(TRACKING_EXPIRY_DEFAULT))
  const [issuedUrl, setIssuedUrl] = useState("")
  const [issuedProjectId, setIssuedProjectId] = useState(null)
  const [issuedExpiresAt, setIssuedExpiresAt] = useState("")
  const [copyNotice, setCopyNotice] = useState("")
  const [copyFallback, setCopyFallback] = useState(false)
  const [previewState, setPreviewState] = useState("idle")
  const [previewError, setPreviewError] = useState("")
  const [previewProjection, setPreviewProjection] = useState(null)
  const requestId = useRef(0)
  const issuedRequest = useRef(0)
  const savingLock = useRef(false)
  const sharingLock = useRef(false)
  const linkLock = useRef(false)
  const projectIdRef = useRef(projectId)
  const authorizedRef = useRef(authorized)
  const expectedUpdatedAtRef = useRef(null)
  const draftRef = useRef(draft)
  const savedDraftRef = useRef(savedDraft)
  const dirty = !draftsEqual(draft, savedDraft)
  const busy = saving || sharingBusy || linkBusy
  const visibleIssuedUrl = authorized && issuedUrl && String(issuedProjectId) === String(projectId) ? issuedUrl : ""

  if (!authorized && (issuedUrl || issuedProjectId || issuedExpiresAt || copyNotice || copyFallback)) {
    setIssuedUrl("")
    setIssuedProjectId(null)
    setIssuedExpiresAt("")
    setCopyNotice("")
    setCopyFallback(false)
  }

  function clearIssuedUrl() {
    issuedRequest.current += 1
    setIssuedUrl("")
    setIssuedProjectId(null)
    setIssuedExpiresAt("")
    setCopyNotice("")
    setCopyFallback(false)
  }

  async function loadTracking(targetId, preserveDraft = false) {
    const current = ++requestId.current
    const [profileResult, linkResult] = await Promise.all([
      readProjectPublicProfile(targetId),
      readProjectTrackingLinkStatus(targetId),
    ])
    if (current !== requestId.current || String(targetId) !== String(projectIdRef.current)) return
    if (!profileResult.ok) {
      setLoadState("error")
      setLoadError(profileResult.message)
      return
    }
    const nextDraft = draftFromProfile(profileResult.profile)
    const draftIsDirty = !draftsEqual(draftRef.current, savedDraftRef.current)
    setProfile(profileResult.profile)
    setSavedDraft(nextDraft)
    if (!preserveDraft) setDraft(nextDraft)
    if (!preserveDraft || !draftIsDirty) {
      expectedUpdatedAtRef.current = profileResult.profile.updated_at ?? null
    }
    setLinks(linkResult.ok ? linkResult.links : [])
    setLoadError(linkResult.ok ? "" : linkResult.message)
    setLoadState("ready")
  }

  useEffect(() => {
    projectIdRef.current = projectId
    authorizedRef.current = authorized
    if (!authorized) issuedRequest.current += 1
  }, [projectId, authorized])

  useEffect(() => {
    draftRef.current = draft
    savedDraftRef.current = savedDraft
  }, [draft, savedDraft])

  useEffect(() => {
    let active = true
    Promise.all([
      readProjectPublicProfile(projectId),
      readProjectTrackingLinkStatus(projectId),
    ]).then(([profileResult, linkResult]) => {
      if (!active) return
      setIssuedUrl("")
      setIssuedProjectId(null)
      setIssuedExpiresAt("")
      setCopyNotice("")
      setCopyFallback(false)
      if (!profileResult.ok) {
        setLoadState("error")
        setLoadError(profileResult.message)
        return
      }
      const nextDraft = draftFromProfile(profileResult.profile)
      setProfile(profileResult.profile)
      setSavedDraft(nextDraft)
      setDraft(nextDraft)
      expectedUpdatedAtRef.current = profileResult.profile.updated_at ?? null
      setLinks(linkResult.ok ? linkResult.links : [])
      setLoadError(linkResult.ok ? "" : linkResult.message)
      setLoadState("ready")
    })
    return () => {
      active = false
      requestId.current += 1
      issuedRequest.current += 1
    }
  }, [projectId])

  useEffect(() => {
    function refreshOnFocus() {
      if (document.visibilityState === "hidden") return
      if (!authorizedRef.current) return
      loadTracking(projectIdRef.current, true)
    }
    window.addEventListener("focus", refreshOnFocus)
    document.addEventListener("visibilitychange", refreshOnFocus)
    return () => {
      window.removeEventListener("focus", refreshOnFocus)
      document.removeEventListener("visibilitychange", refreshOnFocus)
    }
  }, [])

  function updateDraft(key, value) {
    setDraft((current) => ({ ...current, [key]: value }))
    setSuccess("")
  }

  async function saveConfiguration(event) {
    event.preventDefault()
    if (savingLock.current || sharingLock.current || linkLock.current) return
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
    }, expectedUpdatedAtRef.current)
    if (openedProjectId !== projectIdRef.current) {
      savingLock.current = false
      setSaving(false)
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      if (result.stale) await loadTracking(openedProjectId, true)
      savingLock.current = false
      setSaving(false)
      return
    }
    await loadTracking(openedProjectId)
    setSuccess("Public configuration saved.")
    savingLock.current = false
    setSaving(false)
  }

  async function enableSharing() {
    if (sharingLock.current || savingLock.current || linkLock.current) return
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
    if (openedProjectId !== projectIdRef.current) {
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    if (!result.ok) {
      setNotice(result.message)
      if (result.stale) await loadTracking(openedProjectId, true)
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    await loadTracking(openedProjectId)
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
    if (!confirmed || sharingLock.current || savingLock.current || linkLock.current) return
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
    clearIssuedUrl()
    if (String(confirmed.projectId) !== String(projectIdRef.current)) {
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    if (!result.ok) {
      setNotice(result.kind === "network"
        ? "The result of disabling sharing is uncertain. Reload before trying again."
        : result.message)
      await loadTracking(confirmed.projectId, true)
      sharingLock.current = false
      setSharingBusy(false)
      return
    }
    await loadTracking(confirmed.projectId)
    setSuccess("Sharing is disabled. Existing tracking links were revoked.")
    sharingLock.current = false
    setSharingBusy(false)
  }

  function rememberIssuedLink(result, openedProjectId, requestToken) {
    if (
      requestToken !== issuedRequest.current
      || String(openedProjectId) !== String(projectIdRef.current)
      || !authorizedRef.current
    ) {
      return false
    }
    try {
      setIssuedUrl(currentTrackingUrl(result.trackingToken))
      setIssuedProjectId(openedProjectId)
      setIssuedExpiresAt(result.expiresAt || "")
      setCopyNotice("")
      setCopyFallback(false)
      return true
    } catch {
      setNotice("The tracking URL could not be constructed from the trusted application origin.")
      return false
    }
  }

  async function generateLink() {
    if (linkLock.current || savingLock.current || sharingLock.current) return
    const expiryError = validateExpiryDays(Number(expiryDays))
    if (expiryError) {
      setFieldErrors((current) => ({ ...current, expiryDays: expiryError }))
      return
    }
    linkLock.current = true
    setLinkBusy(true)
    setNotice("")
    setSuccess("")
    setFieldErrors((current) => ({ ...current, expiryDays: "" }))
    const openedProjectId = projectId
    const requestToken = ++issuedRequest.current
    const confirmedDays = Number(expiryDays)
    const result = await generateProjectTrackingLink(openedProjectId, confirmedDays)
    if (String(openedProjectId) !== String(projectIdRef.current) || !authorizedRef.current) {
      linkLock.current = false
      setLinkBusy(false)
      return
    }
    if (!result.ok) {
      if (result.kind === "network") {
        setNotice("The result of generating a tracking link is uncertain. Reload the link status before trying again.")
        await loadTracking(openedProjectId, true)
      } else {
        setNotice(result.message)
        if (result.stale) await loadTracking(openedProjectId, true)
      }
      linkLock.current = false
      setLinkBusy(false)
      return
    }
    rememberIssuedLink(result, openedProjectId, requestToken)
    await loadTracking(openedProjectId, true)
    setSuccess("A tracking link was generated. Copy it now. The raw URL cannot be recovered after this display is closed or the page is refreshed.")
    linkLock.current = false
    setLinkBusy(false)
  }

  function askRotate() {
    const current = currentUnrevokedLink(links)
    setConfirmRotate({
      projectId,
      linkId: current?.link_id || null,
      expiresInDays: Number(expiryDays) || TRACKING_EXPIRY_DEFAULT,
    })
  }

  async function rotateLink() {
    const confirmed = confirmRotate
    if (!confirmed || linkLock.current || savingLock.current || sharingLock.current) return
    if (String(confirmed.projectId) !== String(projectId) || !confirmed.linkId) {
      setConfirmRotate(null)
      setNotice("The tracking link has changed. Reload and try again.")
      return
    }
    const expiryError = validateExpiryDays(confirmed.expiresInDays)
    if (expiryError) {
      setNotice(expiryError)
      return
    }
    linkLock.current = true
    setLinkBusy(true)
    setNotice("")
    setSuccess("")
    clearIssuedUrl()
    const requestToken = ++issuedRequest.current
    const result = await rotateProjectTrackingLink(confirmed.projectId, confirmed.linkId, confirmed.expiresInDays)
    setConfirmRotate(null)
    if (String(confirmed.projectId) !== String(projectIdRef.current) || !authorizedRef.current) {
      linkLock.current = false
      setLinkBusy(false)
      return
    }
    if (!result.ok) {
      if (result.kind === "network") {
        setNotice("The result of rotating the tracking link is uncertain. Reload the link status before trying again.")
      } else {
        setNotice(result.message)
      }
      await loadTracking(confirmed.projectId, true)
      linkLock.current = false
      setLinkBusy(false)
      return
    }
    rememberIssuedLink(result, confirmed.projectId, requestToken)
    await loadTracking(confirmed.projectId, true)
    setSuccess("The previous tracking link was replaced. Copy the new URL now. The raw URL cannot be recovered after this display is closed or the page is refreshed.")
    linkLock.current = false
    setLinkBusy(false)
  }

  function askRevoke() {
    const current = currentUnrevokedLink(links)
    setConfirmRevoke({
      projectId,
      linkId: current?.link_id || null,
    })
  }

  async function revokeLink() {
    const confirmed = confirmRevoke
    if (!confirmed || linkLock.current || savingLock.current || sharingLock.current) return
    if (String(confirmed.projectId) !== String(projectId) || !confirmed.linkId) {
      setConfirmRevoke(null)
      setNotice("The tracking link has changed. Reload and try again.")
      return
    }
    linkLock.current = true
    setLinkBusy(true)
    setNotice("")
    setSuccess("")
    const result = await revokeProjectTrackingLink(confirmed.projectId, confirmed.linkId)
    setConfirmRevoke(null)
    clearIssuedUrl()
    if (String(confirmed.projectId) !== String(projectIdRef.current)) {
      linkLock.current = false
      setLinkBusy(false)
      return
    }
    if (!result.ok) {
      setNotice(result.kind === "network"
        ? "The result of revoking the tracking link is uncertain. Reload the link status before trying again."
        : result.message)
      await loadTracking(confirmed.projectId, true)
      linkLock.current = false
      setLinkBusy(false)
      return
    }
    await loadTracking(confirmed.projectId, true)
    setSuccess("The tracking link was revoked. Previously downloaded public information is not erased.")
    linkLock.current = false
    setLinkBusy(false)
  }

  async function loadPreview() {
    const openedProjectId = projectId
    setPreviewState("loading")
    setPreviewError("")
    const result = await previewProjectPublicTracking(openedProjectId)
    if (String(openedProjectId) !== String(projectIdRef.current) || !authorizedRef.current) return
    if (!result.ok) {
      setPreviewState("error")
      setPreviewError(result.message)
      setPreviewProjection(null)
      return
    }
    setPreviewProjection(result.projection)
    setPreviewState("ready")
  }

  async function copyIssuedUrl() {
    if (!visibleIssuedUrl) return
    const result = await copyText(visibleIssuedUrl)
    if (result.ok) {
      setCopyNotice("Tracking link copied.")
      setCopyFallback(false)
      return
    }
    setCopyNotice("The tracking link could not be copied automatically. Select the URL and copy it manually.")
    setCopyFallback(true)
  }

  if (!authorized) {
    return (
      <section className="card card-pad stack tracking-panel">
        <h2>Public project tracking</h2>
        <p className="form-banner">An active administrator is required.</p>
      </section>
    )
  }

  if (loadState === "loading") {
    return (
      <section className="card card-pad stack tracking-panel">
        <h2>Public project tracking</h2>
        <LoadingState label="Loading public tracking settings" />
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
            loadTracking(projectId)
          }}
        >
          Retry
        </button>
      </section>
    )
  }

  const sharingEnabled = Boolean(profile?.sharing_enabled)
  const titleCount = draft.publicTitle.trim().length
  const currentLink = currentUnrevokedLink(links)
  const usableLink = Boolean(currentLink?.usable)
  const canGenerate = sharingEnabled
    && !validatePublicTitle(savedDraft.publicTitle, { required: true })
    && !usableLink
    && !busy
    && !dirty
  const statusLabel = linkStatusLabel(sharingEnabled, links)
  const displayLink = currentLink || links[0] || null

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
      {loadError ? <p className="form-banner">{loadError}</p> : null}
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
            <button type="submit" className="btn btn-primary" disabled={busy || !dirty}>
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
            <button type="button" className="btn btn-danger" onClick={askDisableSharing} disabled={busy}>
              Disable sharing
            </button>
          ) : (
            <button type="button" className="btn btn-primary" onClick={enableSharing} disabled={busy}>
              {sharingBusy ? "Enabling…" : "Enable sharing"}
            </button>
          )}
        </div>
      </details>

      <details className="tracking-section" open>
        <summary>Tracking link</summary>
        <p>Current status: {statusLabel}</p>
        {displayLink ? (
          <dl className="meta-grid">
            <div>
              <dt>Created</dt>
              <dd>{displayLink.created_at ? formatDateTime(displayLink.created_at) : "Unavailable"}</dd>
            </div>
            <div>
              <dt>Expires</dt>
              <dd>{displayLink.expires_at ? formatDateTime(displayLink.expires_at) : "Unavailable"}</dd>
            </div>
            {displayLink.revoked_at ? (
              <div>
                <dt>Revoked</dt>
                <dd>{formatDateTime(displayLink.revoked_at)}</dd>
              </div>
            ) : null}
          </dl>
        ) : (
          <p className="stat-hint">No tracking link has been generated for this project.</p>
        )}
        {!visibleIssuedUrl && usableLink ? (
          <p className="stat-hint">
            The raw tracking URL is no longer available. Rotate the link to obtain a new URL.
          </p>
        ) : null}

        <div className={`field${fieldErrors.expiryDays ? " has-error" : ""}`}>
          <label htmlFor="tracking-expiry-days">Link expiration in days</label>
          <select
            id="tracking-expiry-preset"
            aria-label="Expiration preset"
            value={TRACKING_EXPIRY_PRESETS.includes(Number(expiryDays)) ? expiryDays : "custom"}
            onChange={(event) => {
              if (event.target.value !== "custom") setExpiryDays(event.target.value)
            }}
          >
            {TRACKING_EXPIRY_PRESETS.map((days) => (
              <option key={days} value={String(days)}>{days} days</option>
            ))}
            <option value="custom">Custom</option>
          </select>
          <input
            id="tracking-expiry-days"
            inputMode="numeric"
            value={expiryDays}
            onChange={(event) => setExpiryDays(event.target.value)}
          />
          {fieldErrors.expiryDays ? <p className="field-error">{fieldErrors.expiryDays}</p> : null}
        </div>

        <div className="form-actions tracking-actions">
          <button type="button" className="btn btn-primary" onClick={generateLink} disabled={!canGenerate}>
            {linkBusy ? "Working…" : "Generate tracking link"}
          </button>
          <button type="button" className="btn btn-secondary" onClick={askRotate} disabled={!usableLink || busy}>
            Rotate link
          </button>
          <button type="button" className="btn btn-danger" onClick={askRevoke} disabled={!currentLink || busy}>
            Revoke link
          </button>
        </div>

        {visibleIssuedUrl ? (
          <div className="stack tracking-issued">
            <p className="save-note">Copy this tracking URL now. It cannot be recovered after you dismiss it or refresh the page.</p>
            <p className="stat-hint">
              Browser extensions and malicious scripts remain outside this protection. JavaScript memory cannot be treated as securely erased.
            </p>
            <label htmlFor="issued-tracking-url">One-time tracking URL</label>
            <input id="issued-tracking-url" className="tracking-url" readOnly value={visibleIssuedUrl} />
            {issuedExpiresAt ? <p>Expires {formatDateTime(issuedExpiresAt)}</p> : null}
            <p className="stat-hint">
              This URL uses the approved fragment format. Anyone with this link can open the public tracking page without signing in.
            </p>
            {copyNotice ? <p className={copyFallback ? "form-banner" : "save-note"}>{copyNotice}</p> : null}
            <div className="form-actions tracking-actions">
              <button type="button" className="btn btn-primary" onClick={copyIssuedUrl}>
                Copy tracking link
              </button>
              <button type="button" className="btn btn-secondary" onClick={clearIssuedUrl}>
                Dismiss URL
              </button>
            </div>
          </div>
        ) : null}
      </details>

      <ProjectTrackingContent key={projectId} projectId={projectId} disabled={busy} />

      <details className="tracking-section" open>
        <summary>Public preview</summary>
        <p className="stat-hint">
          Administrator preview. This does not enable public access and does not use a tracking token.
        </p>
        <div className="form-actions tracking-actions">
          <button type="button" className="btn btn-secondary" onClick={loadPreview} disabled={busy || previewState === "loading"}>
            {previewState === "loading" ? "Loading preview…" : "Preview public tracking"}
          </button>
        </div>
        {previewState === "error" ? <p className="form-banner">{previewError}</p> : null}
        {previewState === "ready" && !previewProjection ? (
          <p>Preview is available after sharing is enabled with a public title. Configuration drafts stay private while sharing is disabled.</p>
        ) : null}
        {previewState === "ready" && previewProjection ? (
          <PublicProjectTrackingView projection={previewProjection} />
        ) : null}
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

      {confirmRotate ? (
        <Modal
          title="Rotate tracking link?"
          subtitle="The current tracking link will stop working."
          onClose={() => !linkBusy && setConfirmRotate(null)}
        >
          <div className="stack">
            <p>A new link will be generated and must be shared with the intended recipient again.</p>
            <div className="form-actions tracking-actions">
              <button type="button" className="btn btn-secondary" onClick={() => setConfirmRotate(null)} disabled={linkBusy}>
                Cancel
              </button>
              <button type="button" className="btn btn-danger" onClick={rotateLink} disabled={linkBusy}>
                {linkBusy ? "Rotating…" : "Confirm rotate link"}
              </button>
            </div>
          </div>
        </Modal>
      ) : null}

      {confirmRevoke ? (
        <Modal
          title="Revoke tracking link?"
          subtitle="The existing link will no longer permit subsequent public reads."
          onClose={() => !linkBusy && setConfirmRevoke(null)}
        >
          <div className="stack">
            <p>Previously downloaded public information is not erased. A new link can be generated later if sharing remains enabled.</p>
            <div className="form-actions tracking-actions">
              <button type="button" className="btn btn-secondary" onClick={() => setConfirmRevoke(null)} disabled={linkBusy}>
                Cancel
              </button>
              <button type="button" className="btn btn-danger" onClick={revokeLink} disabled={linkBusy}>
                {linkBusy ? "Revoking…" : "Confirm revoke link"}
              </button>
            </div>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}

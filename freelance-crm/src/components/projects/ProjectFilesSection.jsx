import { useEffect, useState } from "react"
import EmptyState from "../EmptyState.jsx"
import ErrorState from "../ErrorState.jsx"
import LoadingState from "../LoadingState.jsx"
import Modal from "../Modal.jsx"
import { useAuth } from "../../context/AuthContext.jsx"
import { useToast } from "../../context/ToastContext.jsx"
import { projectFileAccept, validateProjectFile } from "../../lib/fileValidation.js"
import { downloadProjectFile, formatFileSize, listProjectFiles, openProjectFile, removeProjectFile, uploadProjectFile } from "../../lib/projectFilesApi.js"
import { formatDateTime } from "../../utils/format.js"

function fileTime(value) {
  if (!value) return "Date unavailable"
  const date = new Date(value)
  if (Number.isNaN(date.getTime())) return "Date unavailable"
  return formatDateTime(value)
}

export default function ProjectFilesSection({ projectId }) {
  const { session, profile } = useAuth()
  const toast = useToast()
  const userId = session?.user?.id || ""
  const isAdmin = profile?.role === "admin"
  const [files, setFiles] = useState([])
  const [listStatus, setListStatus] = useState(projectId ? "loading" : "idle")
  const [notice, setNotice] = useState("")
  const [uploading, setUploading] = useState(false)
  const [reloadKey, setReloadKey] = useState(0)
  const [truncated, setTruncated] = useState(false)
  const [removing, setRemoving] = useState(null)
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    if (!projectId) return undefined
    let active = true
    listProjectFiles(projectId).then((result) => {
      if (!active) return
      if (result.error) {
        setFiles([])
        setTruncated(false)
        setListStatus("error")
        setNotice(result.error)
        return
      }
      setFiles(result.files)
      setTruncated(result.truncated)
      setListStatus("ready")
    })
    return () => {
      active = false
    }
  }, [projectId, reloadKey])

  async function upload(event) {
    const file = event.target.files?.[0]
    event.target.value = ""
    if (!file || uploading) return
    const problem = validateProjectFile(file)
    if (problem) {
      setNotice(problem)
      return
    }
    setUploading(true)
    setNotice("")
    const result = await uploadProjectFile(projectId, userId, file)
    setUploading(false)
    if (result.error) {
      setNotice(result.error)
      toast.error(result.error)
      return
    }
    setNotice("File uploaded.")
    toast.success("File uploaded.")
    setFiles([])
    setListStatus("loading")
    setReloadKey((value) => value + 1)
  }

  async function download(file) {
    const error = await downloadProjectFile(file.path, file.name)
    if (!error) return
    setNotice(error)
  }

  function canRemove(file) {
    return Boolean(file?.path) && (isAdmin || file.uploaderId === userId)
  }

  async function confirmRemove() {
    if (!removing || saving) return
    setSaving(true)
    const result = await removeProjectFile(removing.path, projectId)
    setSaving(false)
    if (result.error) {
      setNotice(result.error)
      toast.error(result.error)
      return
    }
    setRemoving(null)
    setNotice("File removed.")
    toast.success("File removed.")
    setFiles([])
    setListStatus("loading")
    setReloadKey((value) => value + 1)
  }

  async function openFile(file) {
    const tab = window.open("", "_blank")
    if (!tab) {
      setNotice("The browser blocked the new tab. Allow pop-ups for this site and try Open again.")
      return
    }
    const error = await openProjectFile(file.path, tab)
    if (!error) return
    setNotice(error)
  }

  return (
    <section className="card card-pad stack" aria-busy={uploading || listStatus === "loading"}>
      <div className="page-header">
        <div>
          <h2>Project files</h2>
          <p className="stat-hint">Files stored for this project. Anyone who can open the project can open these files.</p>
        </div>
        <label className="btn btn-primary">
          {uploading ? "Uploading…" : "Upload file"}
          <input
            className="sr-only"
            type="file"
            accept={projectFileAccept()}
            onChange={upload}
            disabled={uploading || !projectId || !userId}
          />
        </label>
      </div>
      {uploading ? <p className="stat-hint">Uploading…</p> : null}
      {notice ? <p className="form-banner">{notice}</p> : null}
      {listStatus === "loading" ? <LoadingState label="Loading files" /> : null}
      {listStatus === "error" ? <ErrorState title="Files could not be loaded" text="The file list could not be loaded." /> : null}
      {listStatus === "ready" && files.length === 0 ? <EmptyState title="No files yet" text="No files are stored for this project yet." /> : null}
      {truncated ? <p className="stat-hint">This list shows the first 100 items in a folder. Older files may be omitted.</p> : null}
      {listStatus === "ready" && files.length > 0 ? (
        <ul className="plain-list">
          {files.map((file) => (
            <li key={file.path}>
              <div>
                <strong>{file.name}</strong>
                <p className="stat-hint">
                  {formatFileSize(file.size)}
                  {" · "}
                  {file.mimeType || "Type unavailable"}
                  {" · "}
                  {fileTime(file.uploadedAt)}
                </p>
                <p className="stat-hint">{file.uploaderId ? `Uploader folder ${file.uploaderId}` : "Uploader folder unavailable"}</p>
              </div>
              <div className="page-actions">
                <button type="button" className="btn btn-secondary" onClick={() => download(file)}>
                  Download
                </button>
                <button type="button" className="btn btn-secondary" onClick={() => openFile(file)}>
                  Open
                </button>
                {canRemove(file) ? (
                  <button type="button" className="btn btn-danger-outline" onClick={() => { setNotice(""); setRemoving(file) }}>
                    Remove
                  </button>
                ) : null}
              </div>
            </li>
          ))}
        </ul>
      ) : null}
      {removing ? (
        <Modal title="Remove file" subtitle={`“${removing.name}” will be removed from this project.`} onClose={() => { if (!saving) setRemoving(null) }}>
          <div className="form-actions">
            <button type="button" className="btn btn-danger" onClick={confirmRemove} disabled={saving}>{saving ? "Removing…" : "Remove file"}</button>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setRemoving(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}

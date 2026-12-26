import { useEffect, useRef, useState } from "react"
import Modal from "../Modal.jsx"
import { fetchProjectChoices, createProject, updateProject } from "../../lib/projectsApi.js"
import {
  editorAssociationSnapshot,
  emptyProjectForm,
  formFromProject,
  projectClientDecision,
  validateProjectForm,
} from "../../lib/projectValidation.js"
import ProjectForm from "./ProjectForm.jsx"

export default function ProjectEditor({ mode, project, onClose, onSaved }) {
  const editingProjectId = mode === "edit" ? project?.id ?? null : null
  const [form, setForm] = useState(mode === "edit" && project ? formFromProject(project) : emptyProjectForm())
  const [snapshot, setSnapshot] = useState(() => (mode === "edit" ? editorAssociationSnapshot(project) : null))
  const [choices, setChoices] = useState({ leads: [], clients: [], employers: [], ready: false, message: "", leadListTruncated: false })
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [pendingDecision, setPendingDecision] = useState(null)
  const openedProjectId = useRef(editingProjectId)
  const savingLock = useRef(false)

  useEffect(() => {
    if (openedProjectId.current === editingProjectId) return
    openedProjectId.current = editingProjectId
    setForm(mode === "edit" && project ? formFromProject(project) : emptyProjectForm())
    setSnapshot(mode === "edit" ? editorAssociationSnapshot(project) : null)
    setErrors({})
    setPendingDecision(null)
  }, [mode, editingProjectId, project])

  useEffect(() => {
    let active = true
    fetchProjectChoices(mode === "edit" ? project?.lead_id : null).then((next) => {
      if (!active) return
      setChoices({ ...next, ready: true })
    })
    return () => {
      active = false
    }
  }, [mode, project?.lead_id])

  function changeField(field, value) {
    setPendingDecision(null)
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({
      ...current,
      [field]: undefined,
      clientUserId: field === "leadId" ? undefined : current.clientUserId,
      form: undefined,
    }))
  }

  async function submit(event) {
    event.preventDefault()
    if (savingLock.current || !choices.ready) return
    savingLock.current = true
    try {
      const nextErrors = validateProjectForm(form, choices)
      if (Object.keys(nextErrors).length) {
        setErrors(nextErrors)
        return
      }
      const selectedLead = choices.leads.find((lead) => String(lead.id) === String(form.leadId))
      const decision = projectClientDecision({
        mode,
        originalClientUserId: snapshot?.clientUserId,
        originalLeadId: project?.lead_id,
        form,
        lead: selectedLead,
      })
      if (decision.needsConfirmation && !pendingDecision) {
        setPendingDecision(decision)
        return
      }
      setSaving(true)
      const result = mode === "edit" ? await updateProject(project.id, form, snapshot) : await createProject(form)
      if (!result.ok) {
        setErrors({ form: result.message })
        return
      }
      onSaved(result)
    } catch {
      setErrors({ form: "The project could not be saved." })
    } finally {
      savingLock.current = false
      setSaving(false)
    }
  }

  return (
    <Modal
      title={mode === "edit" ? "Edit project" : "Add project"}
      subtitle={mode === "edit" ? "Changes are saved on this project." : "The project is saved to Supabase."}
      onClose={() => {
        if (!savingLock.current && !saving) onClose()
      }}
    >
      {pendingDecision ? (
        <div className="stack">
          <p className="form-banner">{decisionMessage(pendingDecision)}</p>
          <div className="form-actions">
            <button
              type="button"
              className="btn btn-primary"
              disabled={saving}
              onClick={(event) => submit(event)}
            >
              {saving ? "Saving…" : "Confirm and save"}
            </button>
            <button
              type="button"
              className="btn btn-secondary"
              disabled={saving}
              onClick={() => setPendingDecision(null)}
            >
              Cancel
            </button>
          </div>
        </div>
      ) : (
        <ProjectForm
          form={form}
          errors={errors}
          saving={saving}
          choices={choices}
          mode={mode}
          submitLabel={mode === "edit" ? "Save changes" : "Save project"}
          onChange={changeField}
          onSubmit={submit}
          onCancel={() => {
            if (!savingLock.current && !saving) onClose()
          }}
        />
      )}
    </Modal>
  )
}

function decisionMessage(decision) {
  if (decision.kind === "link_suggested") {
    return "Saving will link this project to the client suggested by the converted lead and grant that client access."
  }
  if (decision.kind === "link_selected") {
    return "Saving will link this project to the selected client and grant that client access. The lead client suggestion was not used."
  }
  if (decision.kind === "mismatch") {
    return "The selected client differs from the client linked to this converted lead. Confirm this mismatch before saving. The lead link will stay unchanged."
  }
  return "Saving will change the project client and update that client's project access."
}

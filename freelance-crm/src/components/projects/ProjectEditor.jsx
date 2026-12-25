import { useEffect, useRef, useState } from "react"
import Modal from "../Modal.jsx"
import { fetchProjectChoices, createProject, updateProject } from "../../lib/projectsApi.js"
import {
  editorAssociationSnapshot,
  emptyProjectForm,
  formFromProject,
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
  const openedProjectId = useRef(editingProjectId)
  const savingLock = useRef(false)

  useEffect(() => {
    if (openedProjectId.current === editingProjectId) return
    openedProjectId.current = editingProjectId
    setForm(mode === "edit" && project ? formFromProject(project) : emptyProjectForm())
    setSnapshot(mode === "edit" ? editorAssociationSnapshot(project) : null)
    setErrors({})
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
    setForm((current) => {
      if (field !== "leadId") return { ...current, [field]: value }
      const lead = choices.leads.find((item) => String(item.id) === String(value))
      return {
        ...current,
        leadId: value,
        clientUserId: lead?.client_user_id || "",
      }
    })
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
      <ProjectForm
        form={form}
        errors={errors}
        saving={saving}
        choices={choices}
        submitLabel={mode === "edit" ? "Save changes" : "Save project"}
        onChange={changeField}
        onSubmit={submit}
        onCancel={() => {
          if (!savingLock.current && !saving) onClose()
        }}
      />
    </Modal>
  )
}

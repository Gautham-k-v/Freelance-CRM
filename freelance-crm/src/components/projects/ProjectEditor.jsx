import { useEffect, useState } from "react"
import Modal from "../Modal.jsx"
import { fetchProjectChoices, createProject, updateProject } from "../../lib/projectsApi.js"
import { emptyProjectForm, formFromProject, validateProjectForm } from "../../lib/projectValidation.js"
import ProjectForm from "./ProjectForm.jsx"

export default function ProjectEditor({ mode, project, onClose, onSaved }) {
  const [form, setForm] = useState(mode === "edit" && project ? formFromProject(project) : emptyProjectForm())
  const [choices, setChoices] = useState({ leads: [], clients: [], employers: [], ready: false, message: "" })
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    let active = true
    fetchProjectChoices().then((next) => {
      if (!active) return
      setChoices({ ...next, ready: true })
    })
    return () => {
      active = false
    }
  }, [])

  function changeField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({ ...current, [field]: undefined, form: undefined }))
  }

  async function submit(event) {
    event.preventDefault()
    if (saving || !choices.ready) return
    const nextErrors = validateProjectForm(form, choices)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    setSaving(true)
    const result = mode === "edit" ? await updateProject(project.id, form) : await createProject(form)
    setSaving(false)
    if (!result.ok) {
      setErrors({ form: result.message })
      return
    }
    onSaved(result)
  }

  return (
    <Modal
      title={mode === "edit" ? "Edit project" : "Add project"}
      subtitle={mode === "edit" ? "Changes are saved on this project." : "The project is saved to Supabase."}
      onClose={() => {
        if (!saving) onClose()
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
          if (!saving) onClose()
        }}
      />
    </Modal>
  )
}

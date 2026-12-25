import { useEffect, useRef, useState } from "react"
import Modal from "../Modal.jsx"
import InvoiceForm from "./InvoiceForm.jsx"
import { fetchClients } from "../../lib/clientsApi.js"
import { createInvoiceDraft, fetchInvoiceProjects } from "../../lib/invoicesApi.js"
import { fetchWorkspaceTaxSettings } from "../../lib/taxSettingsApi.js"
import { defaultDueDate, emptyInvoiceForm, emptyInvoiceLine, invoicePreview, validateInvoiceForm } from "../../lib/invoiceValidation.js"

export default function InvoiceEditor({ onClose, onSaved }) {
  const [form, setForm] = useState(emptyInvoiceForm)
  const [taxLabel, setTaxLabel] = useState("Tax")
  const [taxNotice, setTaxNotice] = useState("")
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [clients, setClients] = useState({ rows: [], status: "loading", message: "" })
  const [projects, setProjects] = useState({ rows: [], status: "ready", message: "" })
  const projectRequest = useRef(0)
  const savingLock = useRef(false)
  const taxTouched = useRef(false)

  useEffect(() => {
    let active = true
    fetchWorkspaceTaxSettings().then((result) => {
      if (!active) return
      if (!result.ok) {
        setTaxNotice("The workspace tax rate could not be loaded. This invoice starts at 0%.")
        return
      }
      setTaxLabel(result.settings.taxLabel || "Tax")
      setForm((current) => (taxTouched.current ? current : { ...current, taxRate: result.settings.defaultTaxRate || "0" }))
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    let active = true
    fetchClients().then((next) => {
      if (!active) return
      setClients(next.status === "ready" ? next : { rows: [], status: "error", message: next.message || "Clients could not be loaded." })
    })
    return () => { active = false }
  }, [])

  function changeField(field, value) {
    if (field === "taxRate") taxTouched.current = true
    if (field === "clientUserId") {
      setForm((current) => ({ ...current, clientUserId: value, projectId: "" }))
      loadProjects(value)
    } else if (field === "issueDate") {
      setForm((current) => ({
        ...current,
        issueDate: value,
        dueDate: current.dueDate === defaultDueDate(current.issueDate) ? defaultDueDate(value) : current.dueDate,
      }))
    } else {
      setForm((current) => ({ ...current, [field]: value }))
    }
    setErrors((current) => ({
      ...current,
      [field]: undefined,
      form: undefined,
      ...(field === "clientUserId" ? { projectId: undefined } : {}),
      ...(field === "issueDate" ? { dueDate: undefined } : {}),
    }))
  }

  function loadProjects(clientUserId) {
    const request = ++projectRequest.current
    if (!clientUserId) {
      setProjects({ rows: [], status: "ready", message: "" })
      return
    }
    setProjects({ rows: [], status: "loading", message: "" })
    fetchInvoiceProjects(clientUserId).then((next) => {
      if (projectRequest.current !== request) return
      setProjects(next)
      setForm((current) => {
        if (current.clientUserId !== clientUserId || !current.projectId) return current
        const listed = next.rows.some((project) => String(project.id) === String(current.projectId))
        return listed ? current : { ...current, projectId: "" }
      })
    })
  }

  function changeItem(key, field, value) {
    setForm((current) => ({
      ...current,
      items: current.items.map((item) => item.key === key ? { ...item, [field]: value } : item),
    }))
    setErrors((current) => ({ ...current, items: undefined, lines: undefined, form: undefined }))
  }

  function addItem() {
    setForm((current) => ({ ...current, items: [...current.items, emptyInvoiceLine()] }))
  }

  function removeItem(key) {
    setForm((current) => current.items.length === 1 ? current : { ...current, items: current.items.filter((item) => item.key !== key) })
  }

  function close() {
    if (savingLock.current) return
    onClose()
  }

  async function submit(event) {
    event.preventDefault()
    if (savingLock.current || clients.status !== "ready" || projects.status === "loading") return
    const nextErrors = validateInvoiceForm(form, clients.rows, projects.rows)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    savingLock.current = true
    setSaving(true)
    try {
      const result = await createInvoiceDraft(form)
      if (!result.ok) {
        savingLock.current = false
        setSaving(false)
        setErrors({ form: result.message })
        return
      }
      onSaved(result.invoiceNumber ? `Draft ${result.invoiceNumber} saved.` : "Draft saved.")
    } catch {
      savingLock.current = false
      setSaving(false)
      setErrors({ form: "The invoice could not be saved." })
    }
  }

  return (
    <Modal title="New invoice" onClose={close}>
      <InvoiceForm
        form={form}
        errors={errors}
        saving={saving}
        clients={clients}
        projects={projects}
        preview={invoicePreview(form)}
        taxLabel={taxLabel}
        taxNotice={taxNotice}
        onChange={changeField}
        onItemChange={changeItem}
        onAddItem={addItem}
        onRemoveItem={removeItem}
        onSubmit={submit}
        onCancel={close}
      />
    </Modal>
  )
}

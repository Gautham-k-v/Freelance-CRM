import { useEffect, useRef, useState } from "react"
import { Link, useNavigate, useParams } from "react-router-dom"
import InvoiceForm from "../components/invoices/InvoiceForm.jsx"
import EmptyState from "../components/EmptyState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchClients } from "../lib/clientsApi.js"
import { fetchInvoice, fetchInvoiceProjects, updateInvoiceDraft } from "../lib/invoicesApi.js"
import { fetchWorkspaceTaxSettings } from "../lib/taxSettingsApi.js"
import { defaultDueDate, emptyInvoiceLine, invoiceFormFromInvoice, invoicePreview, validateInvoiceForm } from "../lib/invoiceValidation.js"

const PROJECT_NOTE = "This project is no longer linked to the selected client. Choose another project, or save the invoice without one."

export default function InvoiceEditPage() {
  const { invoiceId } = useParams()
  const [result, setResult] = useState({ status: "loading", invoiceId: "", row: null, items: [], itemsStatus: "idle", itemsMessage: "", message: "" })
  const ready = result.status === "ready" && result.invoiceId === invoiceId
  usePageTitle(ready ? `Edit ${result.row?.invoice_number || "invoice"}` : "Edit invoice")

  useEffect(() => {
    let active = true
    fetchInvoice(invoiceId).then((next) => {
      if (active) setResult({ ...next, invoiceId })
    })
    return () => { active = false }
  }, [invoiceId])

  if (!ready && result.invoiceId !== invoiceId) return <LoadingState label="Loading invoice" />
  if (result.status === "loading") return <LoadingState label="Loading invoice" />
  if (result.status === "missing") {
    return (
      <Unavailable title="Invoice not found" text="This invoice is not stored." to="/invoices" link="Back to invoices" />
    )
  }
  if (result.status === "denied") {
    return (
      <Unavailable title="Invoice unavailable" text="This account cannot read invoices." to="/invoices" link="Back to invoices" />
    )
  }
  if (result.status !== "ready" || !result.row) {
    return (
      <Unavailable title="Invoice could not be loaded" text={result.message || "The invoice could not be loaded."} to="/invoices" link="Back to invoices" />
    )
  }
  if (result.itemsStatus !== "ready" || result.items.some((item) => !item.id)) {
    return (
      <Unavailable
        title="Line items could not be loaded"
        text={result.itemsMessage || "The stored line items could not be loaded, so this draft cannot be edited yet."}
        to={`/invoices/${invoiceId}`}
        link="Back to invoice"
      />
    )
  }
  if (result.row.status !== "draft") {
    return (
      <Unavailable title="Only a draft can be edited" text="Only a draft invoice can be edited." to={`/invoices/${invoiceId}`} link="Back to invoice" />
    )
  }

  return <DraftInvoiceEditor key={invoiceId} invoice={result.row} items={result.items} />
}

function DraftInvoiceEditor({ invoice, items }) {
  const toast = useToast()
  const navigate = useNavigate()
  const [form, setForm] = useState(() => invoiceFormFromInvoice(invoice, items))
  const [taxLabel, setTaxLabel] = useState("Tax")
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [locked, setLocked] = useState("")
  const [projectNote, setProjectNote] = useState("")
  const [clients, setClients] = useState({ rows: [], status: "loading", message: "" })
  const [projects, setProjects] = useState({
    rows: invoice.project ? [invoice.project] : [],
    status: invoice.client_user_id ? "loading" : "ready",
    message: "",
  })
  const originalItemIds = useRef(items.map((item) => item.id))
  const projectRequest = useRef(0)
  const savingLock = useRef(false)
  const detailsPath = `/invoices/${invoice.id}`

  useEffect(() => {
    let active = true
    fetchWorkspaceTaxSettings().then((result) => {
      if (active && result.ok) setTaxLabel(result.settings.taxLabel || "Tax")
    })
    return () => {
      active = false
    }
  }, [])

  function applyProjects(next, clientUserId, projectId, warnIfMissing) {
    if (next.status !== "ready") {
      setProjects(next)
      return
    }
    const listed = projectId && next.rows.some((project) => String(project.id) === String(projectId))
    setProjects(next)
    if (projectId && !listed) {
      setForm((current) => current.clientUserId === clientUserId ? { ...current, projectId: "" } : current)
      if (warnIfMissing) setProjectNote(PROJECT_NOTE)
    }
  }

  useEffect(() => {
    let active = true
    fetchClients().then((next) => {
      if (!active) return
      if (next.status !== "ready") {
        setClients({ rows: [], status: "error", message: next.message || "Clients could not be loaded." })
        return
      }
      setClients({ rows: withCurrentClient(next.rows, invoice), status: "ready", message: "" })
    })
    return () => { active = false }
  }, [invoice])

  useEffect(() => {
    let active = true
    const request = ++projectRequest.current
    const clientUserId = invoice.client_user_id || ""
    const projectId = invoice.project_id ? String(invoice.project_id) : ""
    if (!clientUserId) return undefined
    fetchInvoiceProjects(clientUserId).then((next) => {
      if (!active || projectRequest.current !== request) return
      applyProjects(next, clientUserId, projectId, true)
    })
    return () => { active = false }
  }, [invoice])

  function changeField(field, value) {
    if (field === "clientUserId") {
      setProjectNote("")
      setForm((current) => ({ ...current, clientUserId: value, projectId: "" }))
      const request = ++projectRequest.current
      if (!value) {
        setProjects({ rows: [], status: "ready", message: "" })
      } else {
        setProjects({ rows: [], status: "loading", message: "" })
        fetchInvoiceProjects(value).then((next) => {
          if (projectRequest.current !== request) return
          applyProjects(next, value, "", false)
        })
      }
    } else if (field === "issueDate") {
      setForm((current) => ({
        ...current,
        issueDate: value,
        dueDate: current.dueDate === defaultDueDate(current.issueDate) ? defaultDueDate(value) : current.dueDate,
      }))
    } else {
      if (field === "projectId") setProjectNote("")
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

  async function submit(event) {
    event.preventDefault()
    if (savingLock.current || clients.status !== "ready") return
    if (projects.status !== "ready") {
      setErrors({ form: projects.message || "Projects for this client could not be loaded." })
      return
    }
    const nextErrors = validateInvoiceForm(form, clients.rows, projects.rows)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    savingLock.current = true
    setSaving(true)
    try {
      const saved = await updateInvoiceDraft(invoice.id, form, originalItemIds.current)
      if (saved.locked) {
        setLocked(saved.message)
        return
      }
      if (!saved.ok) {
        savingLock.current = false
        setSaving(false)
        setErrors({ form: saved.message })
        return
      }
      toast.success("Draft updated.")
      navigate(detailsPath, { state: { notice: "Draft updated.", tone: "success" } })
    } catch {
      savingLock.current = false
      setSaving(false)
      setErrors({ form: "The invoice could not be saved." })
    }
  }

  if (locked) {
    return <Unavailable title="Only a draft can be edited" text={locked} to={detailsPath} link="Back to invoice" />
  }

  return (
    <div className="stack">
      <Link className="text-link" to={detailsPath}>Back to invoice</Link>
      <header className="page-header">
        <div>
          <h1>Edit draft</h1>
          <p>{invoice.invoice_number}</p>
        </div>
      </header>
      <InvoiceForm
        form={form}
        errors={errors}
        saving={saving}
        clients={clients}
        projects={projects}
        preview={invoicePreview(form)}
        taxLabel={taxLabel}
        invoiceNumber={invoice.invoice_number}
        submitLabel="Save changes"
        projectNote={projectNote}
        onChange={changeField}
        onItemChange={changeItem}
        onAddItem={addItem}
        onRemoveItem={removeItem}
        onSubmit={submit}
        onCancel={() => { if (!savingLock.current) navigate(detailsPath) }}
      />
    </div>
  )
}

function withCurrentClient(rows, invoice) {
  if (!invoice.client_user_id || rows.some((client) => client.user_id === invoice.client_user_id)) return rows
  return [{ user_id: invoice.client_user_id, profile: invoice.client?.profile || null }, ...rows]
}

function Unavailable({ title, text, to, link }) {
  return (
    <div className="stack">
      <Link className="text-link" to={to}>{link}</Link>
      <div className="card card-pad">
        <EmptyState title={title} text={text} />
      </div>
    </div>
  )
}

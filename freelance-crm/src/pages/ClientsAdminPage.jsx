import { useEffect, useMemo, useState } from "react"
import { useSearchParams } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { useToast } from "../context/ToastContext.jsx"
import ClientForm from "../components/clients/ClientForm.jsx"
import ClientRoster from "../components/clients/ClientRoster.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { ACCOUNT_STATUS_FILTERS, accountStatusNotice } from "../lib/accountStatus.js"
import { createClientAccount, fetchClients, fetchProjectCounts, resendClientInvite, saveClientDetails, setClientStatus } from "../lib/clientsApi.js"
import { emptyClientForm, formFromClient, validateClientForm } from "../lib/clientValidation.js"

const PAGE_SIZE = 8

export default function ClientsAdminPage() {
  const { profile } = useAuth()
  const toast = useToast()
  const [params] = useSearchParams()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [projectCounts, setProjectCounts] = useState(null)
  const [query, setQuery] = useState(params.get("q") || "")
  const [status, setStatus] = useState("all")
  const [sort, setSort] = useState("newest")
  const [page, setPage] = useState(0)
  const [editor, setEditor] = useState(null)
  const [form, setForm] = useState(emptyClientForm)
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")
  const [confirming, setConfirming] = useState(null)
  usePageTitle("Clients")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchClients().then(setResult)
  }

  useEffect(() => {
    let active = true
    fetchClients().then((next) => {
      if (!active) return
      setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (result.status !== "ready") return undefined
    let active = true
    fetchProjectCounts().then((counts) => {
      if (active) setProjectCounts(counts)
    })
    return () => {
      active = false
    }
  }, [result.status])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    const rows = result.rows.filter((client) => {
      if (status !== "all" && client.profile?.status !== status) return false
      if (!needle) return true
      return [client.profile?.full_name, client.profile?.email, client.company_name]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(needle)
    })
    rows.sort((a, b) => {
      if (sort === "name") return String(a.profile?.full_name || "").localeCompare(String(b.profile?.full_name || ""))
      return String(b.created_at || "").localeCompare(String(a.created_at || ""))
    })
    return rows
  }, [query, result.rows, sort, status])

  const pageCount = Math.max(1, Math.ceil(visible.length / PAGE_SIZE))
  const currentPage = Math.min(page, pageCount - 1)
  const pageRows = visible.slice(currentPage * PAGE_SIZE, currentPage * PAGE_SIZE + PAGE_SIZE)

  function openCreate() {
    setEditor({ mode: "create" })
    setForm(emptyClientForm())
    setErrors({})
  }

  function openEdit(client) {
    setEditor({ mode: "edit", client })
    setForm(formFromClient(client))
    setErrors({})
  }

  function changeField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({ ...current, [field]: undefined, form: undefined }))
  }

  async function submit(event) {
    event.preventDefault()
    const nextErrors = validateClientForm(form)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    setSaving(true)
    if (editor?.mode === "edit") {
      const message = await saveClientDetails(editor.client, form)
      setSaving(false)
      if (message) {
        setErrors({ form: message })
        return
      }
      setNotice("Client updated.")
      toast.success("Client updated.")
    } else {
      const created = await createClientAccount(form)
      setSaving(false)
      if (!created.ok) {
        setErrors({ form: created.message })
        return
      }
      setNotice("Invite sent. The client appears here after Supabase creates the login.")
      toast.success("Invite sent. The client appears here after Supabase creates the login.")
    }
    setEditor(null)
    reload()
  }

  async function applyStatus() {
    if (!confirming) return
    setSaving(true)
    const message = await setClientStatus(confirming.client.user_id, confirming.action.status, confirming.client.profile?.status)
    setSaving(false)
    if (message) {
      setNotice(message)
      if (/status has changed/i.test(message)) {
        setConfirming(null)
        reload()
      }
      return
    }
    setNotice(accountStatusNotice(confirming.client.profile?.status, confirming.action.status, "Client"))
    toast.success(accountStatusNotice(confirming.client.profile?.status, confirming.action.status, "Client"))
    setConfirming(null)
    reload()
  }

  return (
    <div className="stack">
      <PageHeader
        title="Clients"
        subtitle="Client logins and company details stored in Supabase."
        actions={<PrimaryButton onClick={openCreate}>Add client</PrimaryButton>}
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      <div className="toolbar">
        <SearchInput id="client-search" label="Search clients" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search by name, email, or company" />
        <div className="filter">
          <label className="sr-only" htmlFor="client-status-filter">Status</label>
          <select id="client-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            {ACCOUNT_STATUS_FILTERS.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="client-sort">Sort</label>
          <select id="client-sort" value={sort} onChange={(event) => setSort(event.target.value)}>
            <option value="newest">Newest</option>
            <option value="name">Name</option>
          </select>
        </div>
      </div>
      {result.status === "loading" ? <LoadingState label="Loading clients" /> : null}
      {result.status === "missing" || result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Clients could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={result.rows.length === 0 ? "No clients yet" : "No matches"}
            text={result.rows.length === 0 ? "Add a client when you are ready. The list stays empty until Supabase returns one." : "No stored client matches that search or status."}
            action={result.rows.length === 0 ? <PrimaryButton onClick={openCreate}>Add client</PrimaryButton> : null}
          />
        </div>
      ) : null}
      {result.status === "ready" && pageRows.length > 0 ? (
        <ClientRoster clients={pageRows} projectCounts={projectCounts} onEdit={openEdit} onResend={async (client) => {
          setSaving(true)
          const resent = await resendClientInvite(client.user_id)
          setSaving(false)
          setNotice(resent.ok ? "Invite resent." : resent.message)
          if (resent.ok) toast.success("Invite resent.")
          else toast.error(resent.message)
        }} onStatus={(client, action) => {
          if (client.user_id === profile?.id) {
            setNotice("You cannot change your own role or status.")
            return
          }
          setConfirming({ client, action })
        }} />
      ) : null}
      {result.status === "ready" && visible.length > PAGE_SIZE ? (
        <div className="form-actions">
          <button type="button" className="btn btn-secondary" disabled={currentPage === 0} onClick={() => setPage((value) => value - 1)}>
            Previous
          </button>
          <button type="button" className="btn btn-secondary" disabled={currentPage + 1 >= pageCount} onClick={() => setPage((value) => value + 1)}>
            Next
          </button>
        </div>
      ) : null}
      {editor ? (
        <Modal title={editor.mode === "edit" ? "Edit client" : "Add client"} subtitle={editor.mode === "edit" ? "Updates are saved to Supabase." : "Supabase emails this person a link to set their password."} onClose={() => { if (!saving) setEditor(null) }}>
          <ClientForm
            form={form}
            errors={errors}
            saving={saving}
            includeStatus={editor.mode === "edit"}
            submitLabel={editor.mode === "edit" ? "Save changes" : "Send invite"}
            onChange={changeField}
            onSubmit={submit}
            onCancel={() => { if (!saving) setEditor(null) }}
          />
        </Modal>
      ) : null}
      {confirming ? (
        <Modal title={confirming.action.title} subtitle={confirming.action.subtitle} onClose={() => { if (!saving) setConfirming(null) }}>
          <div className="form-actions">
            <PrimaryButton onClick={applyStatus} disabled={saving}>
              {saving ? "Saving…" : confirming.action.label}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setConfirming(null)}>
              Cancel
            </button>
          </div>
        </Modal>
      ) : null}
    </div>
  )
}

import { useEffect, useMemo, useRef, useState } from "react"
import ActionMenu from "../components/ActionMenu.jsx"
import LeadForm from "../components/leads/LeadForm.jsx"
import LeadProjectReview from "../components/leads/LeadProjectReview.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import TableRegion from "../components/TableRegion.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import {
  convertLead,
  createLead,
  deleteLead,
  fetchLeadById,
  fetchLeads,
  linkLeadUnassignedProjects,
  reviewConvertedLeadProjects,
  unlinkLead,
  updateLead,
} from "../lib/leadsApi.js"
import {
  LEAD_STATUSES,
  emptyLeadForm,
  leadFormFromRow,
  leadStatusLabel,
  validateLeadForm,
} from "../lib/leadValidation.js"
import { formatDate, formatInr } from "../utils/format.js"

const PAGE_SIZE = 8

export default function LeadsAdminPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "", truncated: false })
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [sort, setSort] = useState("newest")
  const [page, setPage] = useState(0)
  const [editor, setEditor] = useState(null)
  const [form, setForm] = useState(emptyLeadForm)
  const [errors, setErrors] = useState({})
  const [removing, setRemoving] = useState(null)
  const [pendingConvert, setPendingConvert] = useState(null)
  const [unlinking, setUnlinking] = useState(null)
  const [reviewLead, setReviewLead] = useState(null)
  const [review, setReview] = useState({ rows: [], status: "loading", message: "" })
  const [selectedProjectIds, setSelectedProjectIds] = useState([])
  const [confirmingLink, setConfirmingLink] = useState(false)
  const [confirmedLink, setConfirmedLink] = useState(null)
  const [reviewError, setReviewError] = useState("")
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState({ tone: "", text: "" })
  const saveLock = useRef(false)
  usePageTitle("Leads")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchLeads().then(setResult)
  }

  useEffect(() => {
    let active = true
    fetchLeads().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    const rows = result.rows.filter((row) => {
      if (status !== "all" && row.status !== status) return false
      if (!needle) return true
      const haystack = `${row.name || ""} ${row.company_name || ""} ${row.email || ""}`.toLowerCase()
      return haystack.includes(needle)
    })
    return [...rows].sort((left, right) => {
      if (sort === "name") return String(left.name || "").localeCompare(String(right.name || ""))
      const compared = String(left.created_at || "").localeCompare(String(right.created_at || ""))
      return sort === "oldest" ? compared : -compared
    })
  }, [query, result.rows, sort, status])

  const pageCount = Math.max(1, Math.ceil(visible.length / PAGE_SIZE))
  const currentPage = Math.min(page, pageCount - 1)
  const pageRows = visible.slice(currentPage * PAGE_SIZE, currentPage * PAGE_SIZE + PAGE_SIZE)

  const filtered = Boolean(query.trim()) || status !== "all" || sort !== "newest"
  const isLoading = result.status === "loading"
  const isError = result.status === "error" || result.status === "missing"

  function openCreate() {
    setNotice({ tone: "", text: "" })
    setErrors({})
    setForm(emptyLeadForm())
    setEditor({ mode: "create" })
  }

  function openEdit(row) {
    setNotice({ tone: "", text: "" })
    setErrors({})
    setForm(leadFormFromRow(row))
    setEditor({ mode: "edit", lead: row })
  }

  function closeEditor() {
    if (saveLock.current) return
    setEditor(null)
    setErrors({})
  }

  function changeField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({ ...current, [field]: undefined, form: undefined }))
  }

  async function submitLead(event) {
    event.preventDefault()
    if (saveLock.current || !editor) return
    const nextErrors = validateLeadForm(form)
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length > 0) return
    saveLock.current = true
    setSaving(true)
    setErrors({})
    try {
      const saved = editor.mode === "edit"
        ? await updateLead(editor.lead.id, form)
        : await createLead(form)
      if (!saved.ok) {
        setErrors({ form: saved.message || "The lead could not be saved." })
        return
      }
      setEditor(null)
      setNotice({ tone: "success", text: editor.mode === "edit" ? "Lead updated." : "Lead saved." })
      toast.success(editor.mode === "edit" ? "Lead updated." : "Lead saved.")
      reload()
    } catch {
      setErrors({ form: "The lead could not be saved." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  async function confirmDelete() {
    if (saveLock.current || !removing) return
    saveLock.current = true
    setSaving(true)
    setNotice({ tone: "", text: "" })
    try {
      const removed = await deleteLead(removing.id)
      if (!removed.ok) {
        setNotice({ tone: "error", text: removed.message || "The lead could not be deleted." })
        return
      }
      setRemoving(null)
      setNotice({ tone: "success", text: "Lead deleted." })
      toast.success("Lead deleted.")
      reload()
    } catch {
      setNotice({ tone: "error", text: "The lead could not be deleted." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  async function confirmConvert() {
    if (saveLock.current || !pendingConvert) return
    saveLock.current = true
    setSaving(true)
    setNotice({ tone: "", text: "" })
    try {
      const converted = pendingConvert
      const result = await convertLead(converted.id)
      if (!result.ok) {
        setNotice({ tone: "error", text: result.message || "The lead could not be converted." })
        return
      }
      setPendingConvert(null)
      setNotice({ tone: result.tone === "warning" ? "warning" : "success", text: result.message })
      if (result.tone === "warning") toast.warning(result.message)
      else toast.success(result.message)
      reload()
      await openProjectReview(converted, result.message)
    } catch {
      setNotice({ tone: "error", text: "The lead could not be converted." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  async function openProjectReview(lead, conversionMessage = "") {
    setReviewLead({ ...lead, conversionMessage })
    setSelectedProjectIds([])
    setConfirmingLink(false)
    setConfirmedLink(null)
    setReviewError("")
    setReview({ rows: [], status: "loading", message: "" })
    const latest = await fetchLeadById(lead.id)
    if (latest.status === "ready") setReviewLead({ ...latest.row, conversionMessage })
    const next = await reviewConvertedLeadProjects(lead.id)
    setReview(next)
    if (next.status === "ready") {
      setSelectedProjectIds([])
    }
  }

  function closeProjectReview() {
    if (saveLock.current) return
    setReviewLead(null)
    setSelectedProjectIds([])
    setConfirmingLink(false)
    setConfirmedLink(null)
    setReviewError("")
  }

  function requestProjectLink() {
    const clientId = review.rows[0]?.lead_client_user_id
    if (!reviewLead || !clientId || selectedProjectIds.length === 0) return
    setConfirmedLink({
      leadId: reviewLead.id,
      clientId,
      projectIds: [...selectedProjectIds],
    })
    setReviewError("")
    setConfirmingLink(true)
  }

  function cancelProjectLinkConfirm() {
    if (saving) return
    setConfirmingLink(false)
    setConfirmedLink(null)
  }

  function toggleProject(projectId) {
    setSelectedProjectIds((current) => (
      current.includes(projectId) ? current.filter((id) => id !== projectId) : [...current, projectId]
    ))
  }

  async function confirmProjectLink() {
    if (saveLock.current || !reviewLead || !confirmedLink) return
    saveLock.current = true
    setSaving(true)
    setReviewError("")
    try {
      const latest = await reviewConvertedLeadProjects(confirmedLink.leadId)
      setReview(latest)
      if (latest.status !== "ready") {
        setReviewError(latest.message || "Associated projects could not be loaded.")
        setConfirmingLink(false)
        setConfirmedLink(null)
        return
      }
      const latestClientId = latest.rows[0]?.lead_client_user_id
      if (latestClientId !== confirmedLink.clientId) {
        setConfirmingLink(false)
        setConfirmedLink(null)
        setSelectedProjectIds([])
        setReviewError("The lead's client association changed. Review the projects and confirm again.")
        return
      }
      const eligibleIds = new Set(latest.rows.filter((row) => row.eligible_for_linking).map((row) => row.project_id))
      const staleSelection = confirmedLink.projectIds.some((id) => !eligibleIds.has(id))
      if (staleSelection || confirmedLink.projectIds.length === 0) {
        setConfirmingLink(false)
        setConfirmedLink(null)
        setSelectedProjectIds([])
        setReviewError("The selected projects are no longer eligible. Refresh the review and try again.")
        return
      }
      const result = await linkLeadUnassignedProjects(
        confirmedLink.leadId,
        confirmedLink.clientId,
        confirmedLink.projectIds,
      )
      if (!result.ok) {
        setReviewError(result.message || "The selected projects could not be linked.")
        setConfirmingLink(false)
        setConfirmedLink(null)
        const refreshed = await reviewConvertedLeadProjects(confirmedLink.leadId)
        setReview(refreshed)
        return
      }
      setNotice({
        tone: "success",
        text: `${reviewLead.conversionMessage ? `${reviewLead.conversionMessage} ` : ""}${result.message}`.trim(),
      })
      toast.success(result.message || "Lead projects updated.")
      setReviewLead(null)
      setSelectedProjectIds([])
      setConfirmingLink(false)
      setConfirmedLink(null)
      setReviewError("")
      reload()
    } catch {
      setReviewError("The selected projects could not be linked.")
      setConfirmingLink(false)
      setConfirmedLink(null)
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  async function confirmUnlink() {
    if (saveLock.current || !unlinking) return
    saveLock.current = true
    setSaving(true)
    setNotice({ tone: "", text: "" })
    try {
      const result = await unlinkLead(unlinking.id)
      if (!result.ok) {
        setNotice({ tone: "error", text: result.message || "The lead could not be unlinked." })
        return
      }
      setUnlinking(null)
      setNotice({ tone: "success", text: "Lead unlinked. The client account and projects were left unchanged." })
      toast.success("Lead unlinked. The client account and projects were left unchanged.")
      reload()
    } catch {
      setNotice({ tone: "error", text: "The lead could not be unlinked." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  return (
    <div className="stack">
      <PageHeader
        title="Leads"
        subtitle="People and companies that can be chosen when a project is created."
        actions={<PrimaryButton onClick={openCreate}>Add lead</PrimaryButton>}
      />
      {notice.text && !editor && !removing && !pendingConvert && !unlinking && !reviewLead ? (
        <p className={notice.tone === "success" ? "save-note" : "form-banner"}>{notice.text}</p>
      ) : null}
      <div className="toolbar">
        <SearchInput id="lead-search" label="Search leads" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search by name, company, or email" />
        <div className="filter">
          <label className="sr-only" htmlFor="lead-status-filter">Status</label>
          <select id="lead-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            <option value="all">All statuses</option>
            {LEAD_STATUSES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="lead-sort">Sort</label>
          <select id="lead-sort" value={sort} onChange={(event) => { setSort(event.target.value); setPage(0) }}>
            <option value="newest">Newest</option>
            <option value="oldest">Oldest</option>
            <option value="name">Name</option>
          </select>
        </div>
        {filtered ? (
          <button type="button" className="btn btn-ghost" onClick={() => { setQuery(""); setStatus("all"); setSort("newest"); setPage(0) }}>
            Clear filters
          </button>
        ) : null}
      </div>
      {result.status === "ready" ? <p className="stat-hint">{visible.length} of {result.rows.length} leads</p> : null}
      {isLoading ? <LoadingState label="Loading leads" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Leads could not be loaded" text={result.message || "The lead list could not be loaded."} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={filtered ? "No matches" : "No leads yet"}
            text={filtered ? "Nothing in the loaded leads matches that search or status." : "Leads you save here can be selected on a project."}
          />
        </div>
      ) : null}
      {result.status === "ready" && pageRows.length > 0 ? (
        <LeadList
          rows={pageRows}
          busy={saving}
          onEdit={openEdit}
          onDelete={(row) => { setNotice({ tone: "", text: "" }); setRemoving(row) }}
          onConvert={(row) => { setNotice({ tone: "", text: "" }); setPendingConvert(row) }}
          onUnlink={(row) => { setNotice({ tone: "", text: "" }); setUnlinking(row) }}
          onReview={(row) => { setNotice({ tone: "", text: "" }); openProjectReview(row) }}
        />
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
        <Modal
          title={editor.mode === "edit" ? "Edit lead" : "Add lead"}
          subtitle="The lead is stored in Supabase and can be chosen on a project."
          onClose={closeEditor}
        >
          <LeadForm
            form={form}
            errors={errors}
            saving={saving}
            submitLabel={editor.mode === "edit" ? "Save changes" : "Save lead"}
            onChange={changeField}
            onSubmit={submitLead}
            onCancel={closeEditor}
          />
        </Modal>
      ) : null}
      {removing ? (
        <Modal title="Delete lead" subtitle={`“${removing.name}” will be removed.`} onClose={() => { if (!saving) setRemoving(null) }}>
          {notice.tone === "error" && notice.text ? <p className="form-banner">{notice.text}</p> : null}
          <div className="form-actions">
            <button type="button" className="btn btn-danger" onClick={confirmDelete} disabled={saving}>{saving ? "Deleting…" : "Delete lead"}</button>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setRemoving(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
      {pendingConvert ? (
        <Modal
          title="Convert to client"
          subtitle={`“${pendingConvert.name}” will be linked to a client. An invitation is sent only when this email is not already a client.`}
          onClose={() => { if (!saving) setPendingConvert(null) }}
        >
          {notice.text ? <p className={notice.tone === "success" ? "save-note" : "form-banner"}>{notice.text}</p> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmConvert} disabled={saving}>{saving ? "Converting…" : "Convert to client"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setPendingConvert(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
      {reviewLead ? (
        <Modal
          title="Review associated projects"
          subtitle="Lead conversion is complete. Project linking happens only after you confirm."
          onClose={closeProjectReview}
          wide
        >
          <LeadProjectReview
            leadName={reviewLead.name}
            review={review}
            selectedIds={selectedProjectIds}
            confirming={confirmingLink}
            linking={saving}
            error={reviewError}
            onToggle={toggleProject}
            onRequestLink={requestProjectLink}
            onConfirmLink={confirmProjectLink}
            onCancelConfirm={cancelProjectLinkConfirm}
            onSkip={() => {
              if (reviewLead.conversionMessage) {
                setNotice({ tone: "success", text: `${reviewLead.conversionMessage} Projects were left unchanged.` })
              }
              closeProjectReview()
            }}
            onRetry={() => openProjectReview(reviewLead, reviewLead.conversionMessage)}
          />
        </Modal>
      ) : null}
      {unlinking ? (
        <Modal
          title="Unlink lead"
          subtitle={`“${unlinking.name}” will no longer point at the client. The client account and projects stay as they are.`}
          onClose={() => { if (!saving) setUnlinking(null) }}
        >
          {notice.tone === "error" && notice.text ? <p className="form-banner">{notice.text}</p> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmUnlink} disabled={saving}>{saving ? "Unlinking…" : "Unlink lead"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setUnlinking(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </div>
  )
}

function LeadList({ rows, busy, onEdit, onDelete, onConvert, onUnlink, onReview }) {
  return (
    <>
      <div className="only-cards">
        {rows.map((row) => (
          <article key={row.id} className="card record-card">
            <div className="section-title">
              <h2>{row.name}</h2>
              <StatusBadge status={leadStatusLabel(row.status)} />
            </div>
            <p>{row.company_name || "No company stored"}</p>
            <p>{row.email || "No email stored"}</p>
            <p>{row.phone || "No phone stored"}</p>
            <p>{row.service_required || "No service stored"}</p>
            <p>{row.budget == null ? "No budget stored" : formatInr(row.budget)}</p>
            <p>{linkedLabel(row)}</p>
            <p>{createdLabel(row.created_at)}</p>
            <LeadActions row={row} busy={busy} onEdit={onEdit} onDelete={onDelete} onConvert={onConvert} onUnlink={onUnlink} onReview={onReview} />
          </article>
        ))}
      </div>
      <TableRegion label="Leads table">
        <table className="data">
          <thead>
            <tr>
              <th>Name</th>
              <th>Company</th>
              <th>Email</th>
              <th className="col-secondary">Phone</th>
              <th className="col-secondary">Service</th>
              <th className="col-secondary">Budget</th>
              <th>Status</th>
              <th>Client</th>
              <th className="col-secondary">Created</th>
              <th className="col-actions">Actions</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((row) => (
              <tr key={row.id}>
                <td><span className="strong">{row.name}</span></td>
                <td>{row.company_name || "—"}</td>
                <td>{row.email || "—"}</td>
                <td className="col-secondary">{row.phone || "—"}</td>
                <td className="col-secondary">{row.service_required || "—"}</td>
                <td className="col-secondary">{row.budget == null ? "—" : formatInr(row.budget)}</td>
                <td><StatusBadge status={leadStatusLabel(row.status)} /></td>
                <td>{linkedLabel(row)}</td>
                <td className="col-secondary">{createdLabel(row.created_at)}</td>
                <td className="col-actions"><LeadTableActions row={row} busy={busy} onEdit={onEdit} onDelete={onDelete} onConvert={onConvert} onUnlink={onUnlink} onReview={onReview} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function LeadActions({ row, busy, onEdit, onDelete, onConvert, onUnlink, onReview }) {
  const linked = Boolean(row.client_user_id)
  const email = String(row.email || "").trim()
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" disabled={busy} onClick={() => onEdit(row)}>Edit</button>
      {linked ? (
        <>
          <button type="button" className="btn btn-secondary" disabled={busy} onClick={() => onReview(row)}>Review projects</button>
          <button type="button" className="btn btn-ghost" disabled={busy} onClick={() => onUnlink(row)}>Unlink</button>
        </>
      ) : (
        <button
          type="button"
          className="btn btn-secondary"
          disabled={busy || !email}
          title={email ? "Convert this lead to a client" : "Add an email before converting this lead"}
          onClick={() => onConvert(row)}
        >
          Convert to client
        </button>
      )}
      <button type="button" className="btn btn-danger-outline" disabled={busy} onClick={() => onDelete(row)}>Delete</button>
    </div>
  )
}

function LeadTableActions({ row, busy, onEdit, onDelete, onConvert, onUnlink, onReview }) {
  const linked = Boolean(row.client_user_id)
  const email = String(row.email || "").trim()
  return (
    <div className="table-actions">
      <button type="button" className="btn btn-secondary btn-sm" disabled={busy} onClick={() => onEdit(row)}>Edit</button>
      <ActionMenu
        label="More"
        items={[
          linked
            ? { id: "review", label: "Review projects", disabled: busy, onSelect: () => onReview(row) }
            : {
                id: "convert",
                label: "Convert to client",
                disabled: busy || !email,
                title: email ? "Convert this lead to a client" : "Add an email before converting this lead",
                onSelect: () => onConvert(row),
              },
          linked ? { id: "unlink", label: "Unlink", disabled: busy, onSelect: () => onUnlink(row) } : null,
          { id: "delete", label: "Delete", tone: "danger", disabled: busy, onSelect: () => onDelete(row) },
        ]}
      />
    </div>
  )
}

function linkedLabel(row) {
  if (!row.client_user_id) return "Not linked"
  const when = createdLabel(row.converted_at)
  return when === "—" ? "Linked to a client" : `Linked ${when}`
}

function createdLabel(value) {
  if (!value) return "—"
  return formatDate(String(value).slice(0, 10))
}

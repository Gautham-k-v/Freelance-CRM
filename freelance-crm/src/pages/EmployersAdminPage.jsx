import { useEffect, useMemo, useState } from "react"
import { useSearchParams } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { useToast } from "../context/ToastContext.jsx"
import AccountReviewDialog from "../components/approval/AccountReviewDialog.jsx"
import EmployerForm from "../components/employers/EmployerForm.jsx"
import EmployerRoster from "../components/employers/EmployerRoster.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatCard from "../components/StatCard.jsx"
import { IconEmployers } from "../components/icons.jsx"
import { useAccountReadiness } from "../hooks/useAccountReadiness.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { ACCOUNT_STATUS_FILTERS, accountStatusNotice } from "../lib/accountStatus.js"
import { createEmployerAccount, fetchEmployerProjectCounts, fetchEmployers, resendEmployerInvite, saveEmployerDetails, setEmployerStatus } from "../lib/employersApi.js"
import { emptyEmployerForm, formFromEmployer, validateEmployerForm } from "../lib/employerValidation.js"

const PAGE_SIZE = 8

export default function EmployersAdminPage() {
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
  const [form, setForm] = useState(emptyEmployerForm)
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")
  const [confirming, setConfirming] = useState(null)
  const [reviewing, setReviewing] = useState(null)
  const [reviewNotice, setReviewNotice] = useState("")
  usePageTitle("Employers")
  const readiness = useAccountReadiness(result.rows.map((row) => row.user_id), result.status === "ready")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchEmployers().then(setResult)
    readiness.reload()
  }

  useEffect(() => {
    let active = true
    fetchEmployers().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (result.status !== "ready") return undefined
    let active = true
    fetchEmployerProjectCounts().then((counts) => {
      if (active) setProjectCounts(counts)
    })
    return () => {
      active = false
    }
  }, [result.status])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    const rows = result.rows.filter((employer) => {
      if (status !== "all" && employer.profile?.status !== status) return false
      if (!needle) return true
      return [employer.profile?.full_name, employer.profile?.email, employer.company_name]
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
    setForm(emptyEmployerForm())
    setErrors({})
  }

  function openEdit(employer) {
    setEditor({ mode: "edit", employer })
    setForm(formFromEmployer(employer))
    setErrors({})
  }

  function changeField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({ ...current, [field]: undefined, form: undefined }))
  }

  async function submit(event) {
    event.preventDefault()
    const nextErrors = validateEmployerForm(form)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    setSaving(true)
    if (editor?.mode === "edit") {
      const message = await saveEmployerDetails(editor.employer, form)
      setSaving(false)
      if (message) {
        setErrors({ form: message })
        return
      }
      setNotice("Employer updated.")
      toast.success("Employer updated.")
    } else {
      const created = await createEmployerAccount(form)
      setSaving(false)
      if (!created.ok) {
        setErrors({ form: created.message })
        return
      }
      setNotice("Invite sent. The employer appears here after Supabase creates the login.")
      toast.success("Invite sent. The employer appears here after Supabase creates the login.")
    }
    setEditor(null)
    reload()
  }

  async function applyStatus(employer, nextStatus, reason) {
    if (!employer || saving) return
    setSaving(true)
    const message = await setEmployerStatus(employer.user_id, nextStatus, employer.profile?.status, reason)
    setSaving(false)
    if (message) {
      setNotice(message)
      setReviewNotice(message)
      if (/status has changed/i.test(message)) {
        setConfirming(null)
        setReviewing(null)
        reload()
      }
      return
    }
    setNotice(accountStatusNotice(employer.profile?.status, nextStatus, "Employer"))
    toast.success(accountStatusNotice(employer.profile?.status, nextStatus, "Employer"))
    setConfirming(null)
    setReviewing(null)
    setReviewNotice("")
    reload()
  }

  return (
    <div className="stack">
      <PageHeader
        title="Employers"
        subtitle="Employer logins and company details stored in Supabase."
        actions={<PrimaryButton onClick={openCreate}>Add employer</PrimaryButton>}
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      <section className="stat-grid" aria-label="Employer summary">
        <StatCard icon={<IconEmployers />} label="Pending approval" value={result.status === "ready" ? String(result.rows.filter((row) => row.profile?.status === "pending_approval").length) : result.status === "loading" ? "…" : "0"} hint={result.status === "ready" ? "Waiting for administrator review" : "Checking the database…"} />
      </section>
      {result.status === "ready" && readiness.status === "error" ? (
        <p className="form-banner">
          {readiness.message}{" "}
          <button type="button" className="btn btn-ghost" onClick={() => readiness.reload()}>Retry readiness</button>
        </p>
      ) : null}
      <div className="toolbar">
        <SearchInput id="employer-search" label="Search employers" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search by name, email, or company" />
        <div className="filter">
          <label className="sr-only" htmlFor="employer-status-filter">Status</label>
          <select id="employer-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            {ACCOUNT_STATUS_FILTERS.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="employer-sort">Sort</label>
          <select id="employer-sort" value={sort} onChange={(event) => setSort(event.target.value)}>
            <option value="newest">Newest</option>
            <option value="name">Name</option>
          </select>
        </div>
      </div>
      {result.status === "loading" ? <LoadingState label="Loading employers" /> : null}
      {result.status === "missing" || result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Employers could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={result.rows.length === 0 ? "No employers yet" : "No matches"}
            text={result.rows.length === 0 ? "Add an employer when you are ready. The list stays empty until Supabase returns one." : "No stored employer matches that search or status."}
            action={result.rows.length === 0 ? <PrimaryButton onClick={openCreate}>Add employer</PrimaryButton> : null}
          />
        </div>
      ) : null}
      {result.status === "ready" && pageRows.length > 0 ? (
        <EmployerRoster employers={pageRows} projectCounts={projectCounts} readinessState={readiness} onEdit={openEdit} onReview={(employer) => {
          if (employer.user_id === profile?.id) {
            setNotice("You cannot change your own role or status.")
            return
          }
          setReviewNotice("")
          setReviewing(employer)
        }} onResend={async (employer) => {
          setSaving(true)
          const resent = await resendEmployerInvite(employer.user_id)
          setSaving(false)
          setNotice(resent.ok ? "Invite resent." : resent.message)
          if (resent.ok) toast.success("Invite resent.")
          else toast.error(resent.message)
        }} onStatus={(employer, action) => {
          if (employer.user_id === profile?.id) {
            setNotice("You cannot change your own role or status.")
            return
          }
          setConfirming({ employer, action })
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
        <Modal title={editor.mode === "edit" ? "Edit employer" : "Add employer"} subtitle={editor.mode === "edit" ? "Updates are saved to Supabase." : "Supabase emails this person a link to set their password."} onClose={() => { if (!saving) setEditor(null) }}>
          <EmployerForm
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
            <PrimaryButton onClick={() => applyStatus(confirming.employer, confirming.action.status)} disabled={saving}>
              {saving ? "Saving…" : confirming.action.label}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setConfirming(null)}>
              Cancel
            </button>
          </div>
        </Modal>
      ) : null}
      {reviewing ? (
        <AccountReviewDialog
          account={{
            userId: reviewing.user_id,
            fullName: reviewing.profile?.full_name,
            email: reviewing.profile?.email,
            role: "Employer",
            origin: reviewing.profile?.account_origin,
            registeredAt: readiness.byId[reviewing.user_id]?.registered_at || reviewing.profile?.created_at || reviewing.created_at,
            status: reviewing.profile?.status,
            detailPath: `/employers/${reviewing.id}`,
          }}
          readinessState={readiness}
          saving={saving}
          notice={reviewNotice}
          onClose={() => { if (!saving) setReviewing(null) }}
          onApprove={() => applyStatus(reviewing, "active")}
          onReject={(reason) => applyStatus(reviewing, "rejected", reason)}
        />
      ) : null}
    </div>
  )
}

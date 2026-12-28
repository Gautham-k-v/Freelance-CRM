import { useEffect, useMemo, useState } from "react"
import { useSearchParams } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { useToast } from "../context/ToastContext.jsx"
import AccountReviewDialog from "../components/approval/AccountReviewDialog.jsx"
import DeveloperForm from "../components/developers/DeveloperForm.jsx"
import DeveloperRoster from "../components/developers/DeveloperRoster.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatCard from "../components/StatCard.jsx"
import { IconDevelopers } from "../components/icons.jsx"
import { useAccountReadiness } from "../hooks/useAccountReadiness.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { ACCOUNT_STATUS_FILTERS, accountStatusNotice } from "../lib/accountStatus.js"
import { createDeveloperAccount, fetchAssignmentCounts, fetchDevelopers, resendDeveloperInvite, saveDeveloperDetails, setDeveloperStatus } from "../lib/developersApi.js"
import { fetchTaskCounts } from "../lib/tasksApi.js"
import { emptyDeveloperForm, formFromDeveloper, validateDeveloperForm } from "../lib/developerValidation.js"

const PAGE_SIZE = 8

export default function DevelopersAdminPage() {
  const { profile } = useAuth()
  const toast = useToast()
  const [params] = useSearchParams()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [assignmentCounts, setAssignmentCounts] = useState(null)
  const [taskCounts, setTaskCounts] = useState({ status: "loading", counts: {}, message: "" })
  const [query, setQuery] = useState(params.get("q") || "")
  const [status, setStatus] = useState("all")
  const [designation, setDesignation] = useState("all")
  const [sort, setSort] = useState("newest")
  const [page, setPage] = useState(0)
  const [editor, setEditor] = useState(null)
  const [form, setForm] = useState(emptyDeveloperForm)
  const [errors, setErrors] = useState({})
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")
  const [confirming, setConfirming] = useState(null)
  const [reviewing, setReviewing] = useState(null)
  const [reviewNotice, setReviewNotice] = useState("")
  usePageTitle("Developers")
  const readiness = useAccountReadiness(result.rows.map((row) => row.user_id), result.status === "ready")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    setTaskCounts({ status: "loading", counts: {}, message: "" })
    fetchDevelopers().then(setResult)
    readiness.reload()
  }

  useEffect(() => {
    let active = true
    fetchDevelopers().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (result.status !== "ready") return undefined
    let active = true
    Promise.all([fetchAssignmentCounts(), fetchTaskCounts()]).then(([assignments, tasks]) => {
      if (!active) return
      setAssignmentCounts(assignments.connected ? assignments.counts : null)
      setTaskCounts(tasks.connected ? { status: "ready", counts: tasks.counts, message: "" } : { status: "error", counts: {}, message: tasks.message })
    })
    return () => {
      active = false
    }
  }, [result.status, result.rows])

  const designations = useMemo(() => {
    return [...new Set(result.rows.map((row) => row.designation).filter(Boolean))].sort()
  }, [result.rows])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    const rows = result.rows.filter((developer) => {
      if (status !== "all" && developer.profile?.status !== status) return false
      if (designation !== "all" && developer.designation !== designation) return false
      if (!needle) return true
      return [developer.profile?.full_name, developer.profile?.email, developer.designation, developer.employee_code]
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
  }, [designation, query, result.rows, sort, status])

  const pageCount = Math.max(1, Math.ceil(visible.length / PAGE_SIZE))
  const currentPage = Math.min(page, pageCount - 1)
  const pageRows = visible.slice(currentPage * PAGE_SIZE, currentPage * PAGE_SIZE + PAGE_SIZE)
  const assignedCount = assignmentCounts
    ? result.rows.filter((row) => assignmentCounts[row.user_id]).length
    : null

  function openCreate() {
    setEditor({ mode: "create" })
    setForm(emptyDeveloperForm())
    setErrors({})
  }

  function openEdit(developer) {
    setEditor({ mode: "edit", developer })
    setForm(formFromDeveloper(developer))
    setErrors({})
  }

  function changeField(field, value) {
    setForm((current) => ({ ...current, [field]: value }))
    setErrors((current) => ({ ...current, [field]: undefined, form: undefined }))
  }

  async function submit(event) {
    event.preventDefault()
    const nextErrors = validateDeveloperForm(form)
    if (Object.keys(nextErrors).length) {
      setErrors(nextErrors)
      return
    }
    setSaving(true)
    if (editor?.mode === "edit") {
      const message = await saveDeveloperDetails(editor.developer, form)
      setSaving(false)
      if (message) {
        setErrors({ form: message })
        return
      }
      setNotice("Employee updated.")
      toast.success("Employee updated.")
    } else {
      const created = await createDeveloperAccount(form)
      setSaving(false)
      if (!created.ok) {
        setErrors({ form: created.message })
        return
      }
      setNotice("Invite sent. The employee appears here after Supabase creates the login.")
      toast.success("Invite sent. The employee appears here after Supabase creates the login.")
    }
    setEditor(null)
    reload()
  }

  async function applyStatus(developer, nextStatus, reason) {
    if (!developer || saving) return
    setSaving(true)
    const message = await setDeveloperStatus(developer.user_id, nextStatus, developer.profile?.status, reason)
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
    setNotice(accountStatusNotice(developer.profile?.status, nextStatus, "Employee"))
    toast.success(accountStatusNotice(developer.profile?.status, nextStatus, "Employee"))
    setConfirming(null)
    setReviewing(null)
    setReviewNotice("")
    reload()
  }

  return (
    <div className="stack">
      <PageHeader
        title="Developers / Employees"
        subtitle="Employee logins, roles, and project assignments stored in Supabase."
        actions={<PrimaryButton onClick={openCreate}>Add employee</PrimaryButton>}
      />
      {notice ? <p className="form-banner">{notice}</p> : null}
      <section className="stat-grid" aria-label="Employee summary">
        <StatCard icon={<IconDevelopers />} label="Total employees" value={summaryValue(result, result.rows.length)} hint={summaryHint(result, "Rows in employees")} />
        <StatCard icon={<IconDevelopers />} label="Active" value={summaryValue(result, result.rows.filter((row) => row.profile?.status === "active").length)} hint={summaryHint(result, "Status is active")} />
        <StatCard icon={<IconDevelopers />} label="Inactive" value={summaryValue(result, result.rows.filter((row) => row.profile?.status === "inactive").length)} hint={summaryHint(result, "Status is inactive")} />
        <StatCard icon={<IconDevelopers />} label="Assigned to projects" value={result.status !== "ready" ? summaryValue(result, 0) : assignedCount == null ? "No data available" : String(assignedCount)} hint={result.status !== "ready" ? summaryHint(result, "Employees with a project assignment") : assignedCount == null ? "Assignments are not linked yet" : "Employees with a project assignment"} />
        <StatCard icon={<IconDevelopers />} label="Pending approval" value={summaryValue(result, result.rows.filter((row) => row.profile?.status === "pending_approval").length)} hint={summaryHint(result, "Waiting for administrator review")} />
      </section>
      {result.status === "ready" && readiness.status === "error" ? (
        <p className="form-banner">
          {readiness.message}{" "}
          <button type="button" className="btn btn-ghost" onClick={() => readiness.reload()}>Retry readiness</button>
        </p>
      ) : null}
      <div className="toolbar">
        <SearchInput id="developer-search" label="Search employees" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search by name, email, or designation" />
        <div className="filter">
          <label className="sr-only" htmlFor="developer-status-filter">Status</label>
          <select id="developer-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            {ACCOUNT_STATUS_FILTERS.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="developer-designation-filter">Designation</label>
          <select id="developer-designation-filter" value={designation} onChange={(event) => { setDesignation(event.target.value); setPage(0) }}>
            <option value="all">All designations</option>
            {designations.map((item) => (
              <option key={item} value={item}>{item}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="developer-sort">Sort</label>
          <select id="developer-sort" value={sort} onChange={(event) => setSort(event.target.value)}>
            <option value="newest">Newest</option>
            <option value="name">Name</option>
          </select>
        </div>
      </div>
      {taskCounts.status === "error" ? <p className="form-banner">{taskCounts.message}</p> : null}
      {result.status === "loading" ? <LoadingState label="Loading employees" /> : null}
      {result.status === "missing" || result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Employees could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={result.rows.length === 0 ? "No employees yet" : "No matches"}
            text={result.rows.length === 0 ? "Add an employee when you are ready. The list stays empty until Supabase returns one." : "No stored employee matches that search or filter."}
            action={result.rows.length === 0 ? <PrimaryButton onClick={openCreate}>Add employee</PrimaryButton> : null}
          />
        </div>
      ) : null}
      {result.status === "ready" && pageRows.length > 0 ? (
        <DeveloperRoster developers={pageRows} assignmentCounts={assignmentCounts} taskCounts={taskCounts} readinessState={readiness} onEdit={openEdit} onReview={(developer) => {
          if (developer.user_id === profile?.id) {
            setNotice("You cannot change your own role or status.")
            return
          }
          setReviewNotice("")
          setReviewing(developer)
        }} onResend={async (developer) => {
          setSaving(true)
          const resent = await resendDeveloperInvite(developer.user_id)
          setSaving(false)
          setNotice(resent.ok ? "Invite resent." : resent.message)
          if (resent.ok) toast.success("Invite resent.")
          else toast.error(resent.message)
        }} onStatus={(developer, action) => {
          if (developer.user_id === profile?.id) {
            setNotice("You cannot change your own role or status.")
            return
          }
          setConfirming({ developer, action })
        }} />
      ) : null}
      {result.status === "ready" && visible.length > PAGE_SIZE ? (
        <div className="form-actions">
          <button type="button" className="btn btn-secondary" disabled={currentPage === 0} onClick={() => setPage((value) => value - 1)}>Previous</button>
          <button type="button" className="btn btn-secondary" disabled={currentPage + 1 >= pageCount} onClick={() => setPage((value) => value + 1)}>Next</button>
        </div>
      ) : null}
      {editor ? (
        <Modal title={editor.mode === "edit" ? "Edit employee" : "Add employee"} subtitle={editor.mode === "edit" ? "Updates are saved to Supabase." : "Supabase emails this person a link to set their password. Their role is developer."} onClose={() => { if (!saving) setEditor(null) }}>
          <DeveloperForm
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
            <PrimaryButton onClick={() => applyStatus(confirming.developer, confirming.action.status)} disabled={saving}>{saving ? "Saving…" : confirming.action.label}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setConfirming(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
      {reviewing ? (
        <AccountReviewDialog
          account={{
            userId: reviewing.user_id,
            fullName: reviewing.profile?.full_name,
            email: reviewing.profile?.email,
            role: "Developer",
            origin: reviewing.profile?.account_origin,
            registeredAt: readiness.byId[reviewing.user_id]?.registered_at || reviewing.profile?.created_at || reviewing.created_at,
            status: reviewing.profile?.status,
            detailPath: `/developers/${reviewing.id}`,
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

function summaryValue(result, value) {
  if (result.status === "loading") return "…"
  if (result.status !== "ready") return "0"
  return String(value)
}

function summaryHint(result, readyHint) {
  if (result.status === "loading") return "Checking the database…"
  if (result.status !== "ready") return "No data available"
  return readyHint
}

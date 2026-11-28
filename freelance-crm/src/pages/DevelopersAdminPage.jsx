import { useEffect, useMemo, useState } from "react"
import { useSearchParams } from "react-router-dom"
import DeveloperForm from "../components/developers/DeveloperForm.jsx"
import DeveloperRoster from "../components/developers/DeveloperRoster.jsx"
import EmptyState from "../components/EmptyState.jsx"
import Modal from "../components/Modal.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatCard from "../components/StatCard.jsx"
import { IconDevelopers } from "../components/icons.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { createDeveloperAccount, fetchAssignmentCounts, fetchDevelopers, saveDeveloperDetails, setDeveloperStatus } from "../lib/developersApi.js"
import { fetchTaskCounts } from "../lib/tasksApi.js"
import { emptyDeveloperForm, formFromDeveloper, validateDeveloperForm } from "../lib/developerValidation.js"

const PAGE_SIZE = 8

export default function DevelopersAdminPage() {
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
  usePageTitle("Developers")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    setTaskCounts({ status: "loading", counts: {}, message: "" })
    fetchDevelopers().then(setResult)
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
      const developerStatus = developer.profile?.status === "inactive" ? "inactive" : "active"
      if (status !== "all" && developerStatus !== status) return false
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
    } else {
      const created = await createDeveloperAccount(form)
      setSaving(false)
      if (!created.ok) {
        setErrors({ form: created.message })
        return
      }
      setNotice("Invite sent. The employee appears here after Supabase creates the login.")
    }
    setEditor(null)
    reload()
  }

  async function applyStatus() {
    if (!confirming) return
    setSaving(true)
    const message = await setDeveloperStatus(confirming.developer.user_id, confirming.status)
    setSaving(false)
    if (message) {
      setNotice(message)
      return
    }
    setNotice(confirming.status === "inactive" ? "Employee deactivated. Their records were kept." : "Employee reactivated.")
    setConfirming(null)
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
        <StatCard icon={<IconDevelopers />} label="Active" value={summaryValue(result, result.rows.filter((row) => row.profile?.status !== "inactive").length)} hint={summaryHint(result, "Status is active")} />
        <StatCard icon={<IconDevelopers />} label="Inactive" value={summaryValue(result, result.rows.filter((row) => row.profile?.status === "inactive").length)} hint={summaryHint(result, "Status is inactive")} />
        <StatCard icon={<IconDevelopers />} label="Assigned to projects" value={result.status !== "ready" ? summaryValue(result, 0) : assignedCount == null ? "No data available" : String(assignedCount)} hint={result.status !== "ready" ? summaryHint(result, "Employees with a project assignment") : assignedCount == null ? "Assignments are not linked yet" : "Employees with a project assignment"} />
      </section>
      <div className="toolbar">
        <SearchInput id="developer-search" label="Search employees" value={query} onChange={(value) => { setQuery(value); setPage(0) }} placeholder="Search by name, email, or designation" />
        <div className="filter">
          <label className="sr-only" htmlFor="developer-status-filter">Status</label>
          <select id="developer-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            <option value="all">All</option>
            <option value="active">Active</option>
            <option value="inactive">Inactive</option>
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
      {result.status === "loading" ? <p>Loading employees…</p> : null}
      {result.status === "missing" || result.status === "error" ? (
        <div className="card card-pad">
          <EmptyState title="Employees could not be loaded" text={result.message} />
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
        <DeveloperRoster developers={pageRows} assignmentCounts={assignmentCounts} taskCounts={taskCounts} onEdit={openEdit} onStatus={(developer, next) => setConfirming({ developer, status: next })} />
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
        <Modal title={confirming.status === "inactive" ? "Deactivate employee" : "Reactivate employee"} subtitle="Projects, tasks, and payment history stay in the database." onClose={() => { if (!saving) setConfirming(null) }}>
          <div className="form-actions">
            <PrimaryButton onClick={applyStatus} disabled={saving}>{saving ? "Saving…" : confirming.status === "inactive" ? "Deactivate" : "Reactivate"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setConfirming(null)}>Cancel</button>
          </div>
        </Modal>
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

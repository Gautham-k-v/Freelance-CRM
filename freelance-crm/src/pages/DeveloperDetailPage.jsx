import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import AccountAuditHistory from "../components/approval/AccountAuditHistory.jsx"
import AccountReadinessIndicators, { AccountOriginText } from "../components/approval/AccountReadinessIndicators.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { useAccountReadiness } from "../hooks/useAccountReadiness.js"
import { originIsVerified } from "../lib/accountReadiness.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import {
  assignDeveloperToProject,
  completedAssignmentCount,
  fetchAssignableProjects,
  fetchDeveloper,
  fetchDeveloperAssignments,
  fetchSalaryPayments,
  projectLabel,
  removeDeveloperAssignment,
} from "../lib/developersApi.js"
import { accountStatusLabel } from "../lib/accountStatus.js"
import { fetchAssigneeTaskCount } from "../lib/tasksApi.js"
import { TASK_STATUSES } from "../lib/taskValidation.js"
import { EMPLOYMENT_TYPES, PAY_TYPES, PROJECT_ROLES, labelFor } from "../lib/developerValidation.js"
import { isActiveStatus, projectStatus } from "../lib/projectFields.js"
import { formatDate, formatMoney, initials } from "../utils/format.js"

export default function DeveloperDetailPage() {
  const { developerId } = useParams()
  const [developer, setDeveloper] = useState(null)
  const [state, setState] = useState("loading")
  const [assignments, setAssignments] = useState(null)
  const [projects, setProjects] = useState([])
  const [tasks, setTasks] = useState(null)
  const [payments, setPayments] = useState(null)
  const [projectId, setProjectId] = useState("")
  const [projectRole, setProjectRole] = useState("frontend")
  const [responsibility, setResponsibility] = useState("")
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState("")
  const [removing, setRemoving] = useState(null)
  const readiness = useAccountReadiness(developer?.user_id ? [developer.user_id] : [], Boolean(developer?.user_id))
  usePageTitle(developer?.profile?.full_name || "Employee")

  function loadRelated(userId) {
    fetchDeveloperAssignments(userId).then(setAssignments)
    fetchAssignableProjects().then(setProjects)
    fetchAssigneeTaskCount(userId).then(setTasks)
    fetchSalaryPayments(userId).then(setPayments)
  }

  useEffect(() => {
    let active = true
    fetchDeveloper(developerId).then((result) => {
      if (!active) return
      if (result.status !== "ready") {
        setState(result.status === "missing" ? "missing" : "error")
        return
      }
      setDeveloper(result.row)
      setState("ready")
      loadRelated(result.row.user_id)
    })
    return () => {
      active = false
    }
  }, [developerId])

  async function assign(event) {
    event.preventDefault()
    if (!developer || !projectId) {
      setNotice("Choose a project first.")
      return
    }
    setSaving(true)
    const message = await assignDeveloperToProject(developer.user_id, projectId, projectRole, responsibility)
    setSaving(false)
    if (message) {
      setNotice(message)
      return
    }
    setNotice("Employee assigned to the project.")
    setResponsibility("")
    loadRelated(developer.user_id)
  }

  async function remove() {
    if (!removing || !developer || saving) return
    setSaving(true)
    const message = await removeDeveloperAssignment(removing.id)
    setSaving(false)
    if (message) {
      setNotice(message)
      return
    }
    setNotice("Employee removed from the project. Their other records were kept.")
    setRemoving(null)
    loadRelated(developer.user_id)
  }

  if (state === "loading") return <LoadingState label="Loading employee" />
  if (state !== "ready") {
    return (
      <div className="card card-pad">
        <ErrorState title="Employee unavailable" text="This employee could not be loaded from Supabase." />
      </div>
    )
  }

  const profile = developer.profile || {}
  const status = accountStatusLabel(profile.status)
  const rows = assignments?.rows || []
  const activeProjects = rows.filter((row) => row.project && isActiveStatus(projectStatus(row.project))).length
  const completedProjects = completedAssignmentCount(rows)

  return (
    <div className="stack">
      <Link className="text-link" to="/developers">Back to employees</Link>
      {notice ? <p className="form-banner">{notice}</p> : null}
      <section className="card card-pad profile-hero">
        <span className="avatar lg">{initials(profile.full_name || profile.email)}</span>
        <div className="profile-ident">
          <h1>{profile.full_name || "Unnamed employee"}</h1>
          <p>{profile.email || "No email stored"}</p>
          <StatusBadge status={status} />
        </div>
      </section>
      <section className="card card-pad stack">
        <h2>Personal information</h2>
        <dl className="meta-grid">
          <Info label="Phone" value={profile.phone} />
          <Info label="Employee ID" value={developer.employee_code} />
          <Info label="Status" value={status} />
          <Info label="Joined" value={developer.date_joined ? formatDate(developer.date_joined) : ""} />
          <Info label="Account created" value={developer.created_at ? formatDate(developer.created_at) : ""} />
          <div>
            <dt>Registration origin</dt>
            <dd><AccountOriginText origin={profile.account_origin} verified={originIsVerified(profile)} /></dd>
          </div>
        </dl>
        {readiness.status === "error" ? (
          <p className="form-banner">
            {readiness.message}{" "}
            <button type="button" className="btn btn-ghost" onClick={() => readiness.reload()}>Retry readiness</button>
          </p>
        ) : (
          <AccountReadinessIndicators readiness={readiness.byId[developer.user_id]} readinessStatus={readiness.status} accountStatus={developer.profile?.status} />
        )}
      </section>
      <section className="card card-pad stack">
        <AccountAuditHistory userId={developer.user_id} />
      </section>
      <section className="card card-pad stack">
        <h2>Professional information</h2>
        <dl className="meta-grid">
          <Info label="Designation" value={developer.designation} />
          <Info label="Department" value={developer.department} />
          <Info label="Employment type" value={labelFor(EMPLOYMENT_TYPES, developer.employment_type)} />
          <Info label="Experience" value={developer.experience} />
        </dl>
        <h2>Skills</h2>
        <p>{developer.skills || "No skills are stored."}</p>
        <h2>Notes</h2>
        <p>{developer.notes || "No notes are stored."}</p>
      </section>
      <section className="card card-pad stack">
        <h2>Salary / payment</h2>
        <dl className="meta-grid">
          <Info label="Pay rate" value={developer.pay_rate == null ? "" : formatMoney(Number(developer.pay_rate))} />
          <Info label="Payment type" value={labelFor(PAY_TYPES, developer.pay_type)} />
        </dl>
        {!payments ? <LoadingState label="Loading payments" /> : null}
        {payments && !payments.connected ? <EmptyState title="No linked salary payments" text="Payment rows are not linked to employees yet, so no payment history is shown." /> : null}
        {payments?.connected && payments.rows.length === 0 ? <EmptyState title="No salary payments" text="No payment rows are stored for this employee." /> : null}
        {payments?.connected && payments.rows.length > 0 ? (
          <ul className="plain-list">
            {payments.rows.map((row) => (
              <li key={row.id}>
                <strong>{row.status || row.state || "Payment"}</strong>
                <span>{row.payment_date || row.paid_at || row.created_at || "No date stored"}</span>
              </li>
            ))}
          </ul>
        ) : null}
      </section>
      <section className="card card-pad stack">
        <h2>Workload</h2>
        {!assignments ? <LoadingState label="Loading assignments" /> : null}
        {assignments && !assignments.connected ? <EmptyState title="Projects are not linked" text="Run supabase/developer_management.sql before assigning employees to projects." /> : null}
        {assignments?.connected ? (
          <dl className="meta-grid">
            <Info label="Assigned projects" value={String(rows.length)} />
            <Info label="Active projects" value={String(activeProjects)} />
            <Info label="Completed projects" value={String(completedProjects)} />
          </dl>
        ) : null}
        {assignments?.connected && rows.length === 0 ? <EmptyState title="No projects assigned" text="Assign a stored project when you are ready." /> : null}
        {rows.length > 0 ? (
          <ul className="plain-list">
            {rows.map((row) => (
              <li key={row.id}>
                <strong>{projectLabel(row.project, row.project_id)}</strong>
                <span>{labelFor(PROJECT_ROLES, row.project_role)} · {row.responsibility || "No responsibility stored"} · {row.assigned_at ? formatDate(row.assigned_at) : "No date"}</span>
                <button type="button" className="btn btn-ghost" onClick={() => setRemoving(row)}>Remove</button>
              </li>
            ))}
          </ul>
        ) : null}
        {assignments?.connected ? (
          <form className="stack" onSubmit={assign}>
            <div className="form-grid">
              <div className="field">
                <label htmlFor="assign-project">Project</label>
                <select id="assign-project" value={projectId} onChange={(event) => setProjectId(event.target.value)}>
                  <option value="">Select a project</option>
                  {projects.map((project) => (
                    <option key={project.id} value={project.id}>{projectLabel(project, project.id)}</option>
                  ))}
                </select>
              </div>
              <div className="field">
                <label htmlFor="assign-role">Project role</label>
                <select id="assign-role" value={projectRole} onChange={(event) => setProjectRole(event.target.value)}>
                  {PROJECT_ROLES.map(([value, label]) => (
                    <option key={value} value={value}>{label}</option>
                  ))}
                </select>
              </div>
              <div className="field span-2">
                <label htmlFor="assign-responsibility">Responsibility</label>
                <input id="assign-responsibility" value={responsibility} onChange={(event) => setResponsibility(event.target.value)} />
              </div>
            </div>
            <div className="form-actions">
              <PrimaryButton type="submit" disabled={saving || projects.length === 0}>{saving ? "Saving…" : "Assign to project"}</PrimaryButton>
            </div>
            {projects.length === 0 ? <p>No projects are stored yet, so nobody can be assigned.</p> : null}
          </form>
        ) : null}
      </section>
      <section className="card card-pad stack">
        <h2>Tasks</h2>
        {!tasks ? <LoadingState label="Loading tasks" /> : null}
        {tasks && !tasks.connected ? <ErrorState title="Tasks could not be loaded" text={tasks.message} /> : null}
        {tasks?.connected ? (
          <>
            <dl className="meta-grid">
              <Info label="Total tasks" value={String(tasks.count.total)} />
              {TASK_STATUSES.map(([value, label]) => (
                <Info key={value} label={label} value={String(tasks.count[value])} />
              ))}
            </dl>
            {tasks.count.total === 0 ? <p>No tasks are assigned to this employee.</p> : null}
          </>
        ) : null}
      </section>
      <section className="card card-pad stack">
        <h2>Recent activity</h2>
        <EmptyState title="No recent activity" text="No activity log is stored for employees." />
      </section>
      {removing ? (
        <Modal title="Remove from project" subtitle="This removes the assignment only. The employee, project, and earlier work stay stored." onClose={() => { if (!saving) setRemoving(null) }}>
          <div className="form-actions">
            <PrimaryButton onClick={remove} disabled={saving}>{saving ? "Saving…" : "Remove"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setRemoving(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </div>
  )
}

function Info({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value || "Not stored"}</dd>
    </div>
  )
}

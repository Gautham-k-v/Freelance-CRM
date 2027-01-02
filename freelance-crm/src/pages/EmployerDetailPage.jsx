import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import AccountAuditHistory from "../components/approval/AccountAuditHistory.jsx"
import AccountReadinessIndicators, { AccountOriginText } from "../components/approval/AccountReadinessIndicators.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { useAccountReadiness } from "../hooks/useAccountReadiness.js"
import { originIsVerified } from "../lib/accountReadiness.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { accountStatusLabel } from "../lib/accountStatus.js"
import { fetchEmployer, fetchEmployerPayments, fetchEmployerProjects } from "../lib/employersApi.js"
import { projectName } from "../lib/projectFields.js"
import { formatDate, formatInr, initials } from "../utils/format.js"

export default function EmployerDetailPage() {
  const { employerId } = useParams()
  const [employer, setEmployer] = useState(null)
  const [state, setState] = useState("loading")
  const [projects, setProjects] = useState(null)
  const [payments, setPayments] = useState(null)
  const readiness = useAccountReadiness(employer?.user_id ? [employer.user_id] : [], Boolean(employer?.user_id))
  usePageTitle(employer?.profile?.full_name || "Employer")

  useEffect(() => {
    let active = true
    fetchEmployer(employerId).then((result) => {
      if (!active) return
      if (result.status !== "ready") {
        setState(result.status === "missing" ? "missing" : "error")
        return
      }
      setEmployer(result.row)
      setState("ready")
      fetchEmployerProjects(result.row.user_id).then((summary) => {
        if (!active) return
        setProjects(summary)
        if (!summary.connected) {
          setPayments({ connected: false, total: null })
          return
        }
        fetchEmployerPayments(summary.rows.map((project) => project.id)).then((paymentSummary) => {
          if (active) setPayments(paymentSummary)
        })
      })
    })
    return () => {
      active = false
    }
  }, [employerId])

  if (state === "loading") return <LoadingState label="Loading employer" />
  if (state !== "ready") {
    return (
      <div className="card card-pad">
        <ErrorState title="Employer unavailable" text="This employer could not be loaded from Supabase." />
      </div>
    )
  }

  const profile = employer.profile || {}
  const status = accountStatusLabel(profile.status)

  return (
    <div className="stack">
      <Link className="text-link" to="/employers">Back to employers</Link>
      <section className="card card-pad profile-hero">
        <span className="avatar lg">{initials(profile.full_name || profile.email)}</span>
        <div className="profile-ident">
          <h1>{profile.full_name || "Unnamed employer"}</h1>
          <p>{profile.email || "No email stored"}</p>
          <StatusBadge status={status} />
        </div>
      </section>
      <section className="card card-pad stack">
        <h2>Company</h2>
        <dl className="meta-grid">
          <Info label="Phone" value={profile.phone} />
          <Info label="Company" value={employer.company_name} />
          <Info label="Website" value={employer.website} />
          <Info label="Address" value={employer.address} />
          <Info label="Status" value={status} />
          <Info label="Created" value={employer.created_at ? formatDate(employer.created_at) : ""} />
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
          <AccountReadinessIndicators readiness={readiness.byId[employer.user_id]} readinessStatus={readiness.status} accountStatus={employer.profile?.status} />
        )}
      </section>
      <section className="card card-pad stack">
        <AccountAuditHistory userId={employer.user_id} />
        <h2>Company description</h2>
        <p>{employer.company_description || "No company description is stored."}</p>
        <h2>Notes</h2>
        <p>{employer.notes || "No notes are stored."}</p>
      </section>
      <section className="card card-pad stack">
        <h2>Developers</h2>
        <EmptyState title="Developers are not linked" text="There is no database link from a developer to an employer yet, so no developer list is shown." />
      </section>
      <section className="card card-pad stack">
        <h2>Projects</h2>
        {!projects ? <LoadingState label="Loading projects" /> : null}
        {projects && !projects.connected ? <EmptyState title="Projects are not linked" text="Project rows do not have an employer field yet, so no projects are shown." /> : null}
        {projects?.connected && projects.rows.length === 0 ? <EmptyState title="No projects yet" text="No projects are stored for this employer." /> : null}
        {projects?.connected && projects.rows.length > 0 ? (
          <ul className="plain-list">
            {projects.rows.map((project) => (
              <li key={project.id}>
                <Link className="text-link" to={`/projects/${project.id}`}>
                  <strong>{projectName(project)}</strong>
                </Link>
              </li>
            ))}
          </ul>
        ) : null}
      </section>
      <section className="card card-pad stack">
        <h2>Milestone payments</h2>
        <p className="stat-hint">These amounts come from milestone payment records. They are not invoice revenue.</p>
        {!payments ? <LoadingState label="Loading milestone payments" /> : null}
        {payments && !payments.connected ? <ErrorState title="Milestone payments could not be loaded" text="Milestone payment rows could not be read for this employer." /> : null}
        {payments?.connected && payments.total == null ? <EmptyState title="No milestone payments" text="No milestone payment amount is stored for this employer." /> : null}
        {payments?.connected && payments.total != null ? <p>{formatInr(payments.total)} in milestone payments</p> : null}
      </section>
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

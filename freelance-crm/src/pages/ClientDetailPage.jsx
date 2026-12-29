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
import { fetchClient, fetchProjectSummary } from "../lib/clientsApi.js"
import { fetchClientInvoiceSummary } from "../lib/invoicesApi.js"
import { humanStatus, progressPercent, projectDeadline, projectName, projectStart, projectStatus } from "../lib/projectFields.js"
import { formatDate, formatInr, initials } from "../utils/format.js"

export default function ClientDetailPage() {
  const { clientId } = useParams()
  const [client, setClient] = useState(null)
  const [state, setState] = useState("loading")
  const [projects, setProjects] = useState(null)
  const [invoices, setInvoices] = useState(null)
  const readiness = useAccountReadiness(client?.user_id ? [client.user_id] : [], Boolean(client?.user_id))
  usePageTitle(client?.profile?.full_name || "Client")

  useEffect(() => {
    let active = true
    fetchClient(clientId).then((result) => {
      if (!active) return
      if (result.status !== "ready") {
        setState(result.status === "missing" ? "missing" : "error")
        return
      }
      setClient(result.row)
      setState("ready")
      fetchProjectSummary(result.row.user_id).then((summary) => {
        if (active) setProjects(summary)
      })
      fetchClientInvoiceSummary(result.row.user_id).then((summary) => {
        if (active) setInvoices(summary)
      })
    })
    return () => {
      active = false
    }
  }, [clientId])

  if (state === "loading") return <LoadingState label="Loading client" />
  if (state !== "ready") {
    return (
      <div className="card card-pad">
        <ErrorState title="Client unavailable" text="This client could not be loaded from Supabase." />
      </div>
    )
  }

  const profile = client.profile || {}
  const status = accountStatusLabel(profile.status)

  return (
    <div className="stack">
      <Link className="text-link" to="/clients">Back to clients</Link>
      <section className="card card-pad profile-hero">
        <span className="avatar lg">{initials(profile.full_name || profile.email)}</span>
        <div className="profile-ident">
          <h1>{profile.full_name || "Unnamed client"}</h1>
          <p>{profile.email || "No email stored"}</p>
          <StatusBadge status={status} />
        </div>
      </section>
      <section className="card card-pad">
        <h2>Basic information</h2>
        <dl className="meta-grid">
          <Info label="Phone" value={profile.phone} />
          <Info label="Company" value={client.company_name} />
          <Info label="Website" value={client.website} />
          <Info label="Address" value={client.address} />
          <Info label="Status" value={status} />
          <Info label="Created" value={client.created_at ? formatDate(client.created_at) : ""} />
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
          <AccountReadinessIndicators readiness={readiness.byId[client.user_id]} readinessStatus={readiness.status} accountStatus={profile.status} />
        )}
        <h2>Notes</h2>
        <p>{client.notes || "No notes are stored."}</p>
      </section>
      <section className="card card-pad stack">
        <AccountAuditHistory userId={client.user_id} />
      </section>
      <section className="card card-pad stack">
        <h2>Projects</h2>
        {!projects ? <LoadingState label="Loading projects" /> : null}
        {projects?.status === "error" ? <ErrorState title="Projects could not be loaded" text="The projects linked to this client could not be read." /> : null}
        {projects?.status === "ready" ? (
          <>
            <dl className="meta-grid">
              <Info label="Total projects" value={String(projects.total)} />
              <Info label="Active projects" value={String(projects.active)} />
              <Info label="Completed projects" value={String(projects.completed)} />
            </dl>
            {projects.rows.length === 0 ? <EmptyState title="No projects assigned" text="No projects are linked to this client." /> : projects.rows.map((project) => (
              <ClientProject key={project.id} project={project} />
            ))}
          </>
        ) : null}
      </section>
      <section className="card card-pad stack">
        <h2>Invoice summary</h2>
        <p className="stat-hint">Sent and paid invoices. Drafts, void invoices, and void payment rows are excluded.</p>
        {!invoices ? <LoadingState label="Loading invoice totals" /> : null}
        {invoices?.status === "error" ? (
          <ErrorState title="Invoice totals could not be loaded" text={invoices.message || "The invoice totals for this client could not be read."} />
        ) : null}
        {invoices?.status === "empty" ? (
          <EmptyState title="No sent or paid invoices" text="This client has no sent or paid invoices. Draft and void invoices are not included." />
        ) : null}
        {invoices?.status === "ready" ? (
          <dl className="meta-grid">
            <Info label="Invoice total" value={formatInr(invoices.totalPaise / 100)} />
            <Info label="Recorded payments" value={formatInr(invoices.recordedPaise / 100)} />
            <Info label="Outstanding" value={formatInr(invoices.outstandingPaise / 100)} />
            <Info label="Overdue" value={formatInr(invoices.overduePaise / 100)} />
          </dl>
        ) : null}
      </section>
      <section className="card card-pad">
        <h2>Activity</h2>
        <EmptyState title="No recent activity" text="No activity log is stored for clients." />
      </section>
    </div>
  )
}

function ClientProject({ project }) {
  const status = projectStatus(project)
  const progress = progressPercent(project)
  const start = projectStart(project)
  const deadline = projectDeadline(project)

  return (
    <article className="card record-card">
      <div className="section-title">
        <h3>
          <Link to={`/projects/${project.id}`}>{projectName(project)}</Link>
        </h3>
        {status ? <StatusBadge status={humanStatus(status)} /> : null}
      </div>
      <dl className="meta-grid">
        {status ? null : <Info label="Status" value="" />}
        <Info label="Progress" value={progress == null ? "No tasks yet" : `${progress}%`} />
        <Info label="Start" value={start ? formatDate(start) : ""} />
        <Info label="Due" value={deadline ? formatDate(deadline) : ""} />
      </dl>
      {progress != null ? (
        <div className="progress-track" role="img" aria-label={`${progress}% complete`}>
          <span className="progress-fill is-progress" style={{ width: `${progress}%` }} />
        </div>
      ) : null}
    </article>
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

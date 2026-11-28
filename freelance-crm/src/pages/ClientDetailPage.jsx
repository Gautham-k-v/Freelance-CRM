import { useEffect, useState } from "react"
import { Link, useParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchClient, fetchPaymentSummary, fetchProjectSummary } from "../lib/clientsApi.js"
import { formatDate, formatMoney, initials } from "../utils/format.js"

export default function ClientDetailPage() {
  const { clientId } = useParams()
  const [client, setClient] = useState(null)
  const [state, setState] = useState("loading")
  const [projects, setProjects] = useState(null)
  const [payments, setPayments] = useState(null)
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
      fetchPaymentSummary(result.row.user_id).then((summary) => {
        if (active) setPayments(summary)
      })
    })
    return () => {
      active = false
    }
  }, [clientId])

  if (state === "loading") return <p>Loading client…</p>
  if (state !== "ready") {
    return (
      <div className="card card-pad">
        <EmptyState title="Client unavailable" text="This client could not be loaded from Supabase." />
      </div>
    )
  }

  const profile = client.profile || {}
  const status = profile.status === "inactive" ? "Inactive" : "Active"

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
        </dl>
        <h2>Notes</h2>
        <p>{client.notes || "No notes are stored."}</p>
      </section>
      <section className="card card-pad stack">
        <h2>Projects</h2>
        {!projects ? <p>Loading projects…</p> : null}
        {projects && !projects.connected ? <EmptyState title="Projects module not yet connected" text="Project rows are not linked to this client yet, so no project counts are shown." /> : null}
        {projects?.connected ? (
          <dl className="meta-grid">
            <Info label="Total projects" value={String(projects.total)} />
            <Info label="Active projects" value={String(projects.active)} />
            <Info label="Completed projects" value={String(projects.completed)} />
          </dl>
        ) : null}
      </section>
      <section className="card card-pad stack">
        <h2>Financial information</h2>
        {!payments ? <p>Loading payments…</p> : null}
        {payments && !payments.connected ? <EmptyState title="No linked invoices" text="Payment rows are not linked to this client yet, so no amounts are shown." /> : null}
        {payments?.connected && payments.total == null ? <EmptyState title="No amounts stored" text="Linked payment rows do not include an amount yet." /> : null}
        {payments?.connected && payments.total != null ? (
          <dl className="meta-grid">
            <Info label="Total recorded" value={formatMoney(payments.total)} />
            <Info label="Paid" value={formatMoney(payments.paid)} />
            <Info label="Outstanding" value={formatMoney(payments.outstanding)} />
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

function Info({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value || "Not stored"}</dd>
    </div>
  )
}

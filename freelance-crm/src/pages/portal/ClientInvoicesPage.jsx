import { useEffect, useState } from "react"
import EmptyState from "../../components/EmptyState.jsx"
import PageHeader from "../../components/PageHeader.jsx"
import { usePageTitle } from "../../hooks/usePageTitle.js"
import { loadRows, recordFacts, recordTitle } from "../../lib/crmAccess.js"

export default function ClientInvoicesPage() {
  const [result, setResult] = useState({ rows: [], status: "unavailable" })
  usePageTitle("Invoices")

  useEffect(() => {
    let active = true
    loadRows("payments", { limit: 50 }).then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  return (
    <div className="stack">
      <PageHeader
        title="Invoices"
        subtitle="There is no separate invoices table. This page lists payment rows Supabase allows this client to read."
      />
      {result.status === "missing" ? (
        <div className="card card-pad">
          <EmptyState title="No invoices yet" text="Payments are not in the database, so no invoice list is shown." />
        </div>
      ) : result.status !== "ready" ? (
        <div className="card card-pad">
          <EmptyState title="Invoices are not shared" text="This client cannot read payment rows yet. An admin can grant a payment record from Settings." />
        </div>
      ) : result.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No invoices yet" text="No payment rows were returned for this account." />
        </div>
      ) : (
        <div className="record-list">
          {result.rows.map((row) => (
            <article key={row.id} className="card record-card">
              <strong>{recordTitle(row)}</strong>
              {(recordFacts(row).length ? recordFacts(row) : ["No amount or status was stored on this payment."]).map((fact) => (
                <span key={fact}>{fact}</span>
              ))}
            </article>
          ))}
        </div>
      )}
    </div>
  )
}

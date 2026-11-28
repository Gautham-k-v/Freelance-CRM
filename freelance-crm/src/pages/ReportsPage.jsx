import { useEffect, useState } from "react"
import EmptyState from "../components/EmptyState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import StatCard from "../components/StatCard.jsx"
import { IconClients, IconPayments, IconProjects } from "../components/icons.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loadCount } from "../lib/crmAccess.js"

function valueFor(result) {
  if (!result) return "…"
  if (result.status !== "ready") return "0"
  return String(result.count ?? 0)
}

function hintFor(result) {
  if (!result) return "Checking the database…"
  if (result.status === "unavailable") return "Could not load this count."
  if (result.status !== "ready") return "No data available"
  return "Rows the admin can read"
}

export default function ReportsPage() {
  const [counts, setCounts] = useState(null)
  usePageTitle("Reports & Analytics")

  useEffect(() => {
    let active = true
    Promise.all([loadCount("projects"), loadCount("clients"), loadCount("payments")]).then((results) => {
      if (active) setCounts(results)
    })
    return () => {
      active = false
    }
  }, [])

  return (
    <div className="stack">
      <PageHeader
        title="Reports & Analytics"
        subtitle="Row counts come from Supabase. Charts stay empty until they read those same records."
      />
      <section className="stat-grid cols-3" aria-label="Report totals">
        <StatCard icon={<IconProjects />} label="Projects" value={valueFor(counts?.[0])} hint={hintFor(counts?.[0])} />
        <StatCard icon={<IconClients />} label="Clients" value={valueFor(counts?.[1])} hint={hintFor(counts?.[1])} />
        <StatCard icon={<IconPayments />} label="Payments" value={valueFor(counts?.[2])} hint={hintFor(counts?.[2])} />
      </section>
      <article className="card card-pad stack">
        <h2>Revenue</h2>
        <EmptyState title="No data available" text="No revenue chart is connected yet." />
      </article>
      <article className="card card-pad stack">
        <h2>Delivery</h2>
        <EmptyState title="No data available" text="No project chart is connected yet." />
      </article>
    </div>
  )
}

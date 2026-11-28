import { useEffect, useMemo, useState } from "react"
import { Link, useSearchParams } from "react-router-dom"
import EmptyState from "../components/EmptyState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { loadRows, recordFacts, recordTitle } from "../lib/crmAccess.js"

const MODULES = {
  clients: {
    title: "Clients",
    description: "People and companies you work with.",
    action: "Add client",
    table: "clients",
    empty: "No clients yet.",
    missing: "No clients yet.",
  },
  projects: {
    title: "Projects",
    description: "Work currently tracked in the database.",
    action: "Add project",
    table: "projects",
    empty: "No projects created yet.",
    missing: "No projects created yet.",
  },
  developers: {
    title: "Developers / Employees",
    description: "People who work on projects.",
    action: "Add developer",
    table: "developers",
    fallback: { table: "profiles", role: "developer" },
    fallbackNote: "A developers table is not in the database. This list shows accounts whose role is developer.",
    empty: "No developers yet.",
    missing: "No developers yet.",
  },
  employers: {
    title: "Employers",
    description: "Organizations that hire the studio.",
    action: "Add employer",
    table: "employers",
    empty: "No employers yet.",
    missing: "No employers yet.",
  },
  tasks: {
    title: "Tasks",
    description: "Work items, status, and priority.",
    action: "Add task",
    table: "tasks",
    empty: "No tasks yet.",
    missing: "No tasks yet.",
  },
  messages: {
    title: "Messages",
    description: "Project conversations the admin is allowed to read.",
    action: "New message",
    table: "messages",
    fallback: { table: "project_messages" },
    fallbackNote: "A messages inbox table is not in the database. These rows are project messages.",
    empty: "No conversations yet.",
    missing: "No conversations yet.",
  },
  notifications: {
    title: "Notifications",
    description: "Alerts for the admin workspace.",
    action: "Mark all read",
    table: "notifications",
    empty: "No notifications.",
    missing: "No notifications.",
  },
  invoices: {
    title: "Invoices",
    description: "Bills sent to clients.",
    action: "Add invoice",
    table: "invoices",
    empty: "No invoices yet.",
    missing: "No invoices yet.",
  },
  expenses: {
    title: "Expenses",
    description: "Money spent on the studio.",
    action: "Add expense",
    table: "expenses",
    empty: "No expenses recorded.",
    missing: "No expenses recorded.",
  },
  payments: {
    title: "Salary & Payments",
    description: "Payments the admin account is allowed to read.",
    action: "Add payment",
    table: "payments",
    empty: "No payments recorded.",
    missing: "No payments recorded.",
  },
}

export default function AdminModulePage({ moduleKey }) {
  const module = MODULES[moduleKey]
  const [params] = useSearchParams()
  const [query, setQuery] = useState(params.get("q") || "")
  const [result, setResult] = useState({ rows: [], status: "loading" })
  const [note, setNote] = useState("")
  usePageTitle(module.title)

  useEffect(() => {
    let active = true
    loadRows(module.table).then(async (primary) => {
      if (!active) return
      if (primary.status === "missing" && module.fallback) {
        const fallback = await loadRows(module.fallback.table, { role: module.fallback.role })
        if (!active) return
        setResult(fallback)
        setNote(fallback.status === "ready" ? module.fallbackNote : "")
        return
      }
      setResult(primary)
      setNote("")
    })
    return () => {
      active = false
    }
  }, [module])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    if (!needle) return result.rows
    return result.rows.filter((row) =>
      Object.values(row)
        .filter((value) => value != null && typeof value !== "object")
        .join(" ")
        .toLowerCase()
        .includes(needle),
    )
  }, [query, result.rows])

  const isLoading = result.status === "loading"
  const isError = result.status === "unavailable"
  const isEmpty = result.status === "missing" || (result.status === "ready" && visible.length === 0)

  return (
    <div className="stack">
      <PageHeader
        title={module.title}
        subtitle={module.description}
        actions={
          <PrimaryButton disabled title="Creating records is not connected yet">
            {module.action}
          </PrimaryButton>
        }
      />
      <p className="stat-hint">The button is visible for the layout. Saving new records is not connected yet, so it does not write to Supabase.</p>
      {note ? <p className="stat-hint">{note}</p> : null}
      <SearchInput id={`${moduleKey}-search`} label={`Search ${module.title}`} value={query} onChange={setQuery} placeholder={`Search ${module.title.toLowerCase()}`} />
      {isLoading ? <p>Loading…</p> : null}
      {isError ? (
        <div className="card card-pad">
          <EmptyState title="Could not load records" text="Supabase did not return this list. Nothing is filled in to replace it." />
        </div>
      ) : null}
      {isEmpty ? (
        <div className="card card-pad">
          <EmptyState
            title={query && result.status === "ready" ? "No matches" : module.empty}
            text={query && result.status === "ready" ? "Nothing in the loaded rows matches that search." : "No records are stored for this section."}
          />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <div className="record-list">
          {visible.map((row) => {
            const title = recordTitle(row)
            const facts = recordFacts(row).length ? recordFacts(row) : ["No status or amount fields on this row"]
            if (moduleKey === "projects" && row.id != null) {
              return (
                <Link key={row.id} to={`/projects/${row.id}`} className="card record-card">
                  <strong>{title}</strong>
                  {facts.map((fact) => (
                    <span key={fact}>{fact}</span>
                  ))}
                </Link>
              )
            }
            return (
              <article key={row.id || title} className="card record-card">
                <strong>{title}</strong>
                {facts.map((fact) => (
                  <span key={fact}>{fact}</span>
                ))}
              </article>
            )
          })}
        </div>
      ) : null}
    </div>
  )
}

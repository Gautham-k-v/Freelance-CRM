import { useEffect, useMemo, useState } from "react"
import { useLocation } from "react-router-dom"
import InvoiceRoster from "../components/invoices/InvoiceRoster.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import { IconInvoices } from "../components/icons.jsx"
import PageHeader from "../components/PageHeader.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatCard from "../components/StatCard.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import InvoiceEditor from "../components/invoices/InvoiceEditor.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { fetchInvoices, invoiceDisplayStatus, invoiceIsOverdue, localDateKey } from "../lib/invoicesApi.js"
import { projectName } from "../lib/projectFields.js"

const PAGE_SIZE = 8

export default function InvoicesAdminPage() {
  const toast = useToast()
  const location = useLocation()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [sort, setSort] = useState("newest")
  const [page, setPage] = useState(0)
  const [creating, setCreating] = useState(false)
  const [notice, setNotice] = useState(location.state?.notice || "")
  const today = localDateKey()
  usePageTitle("Invoices")

  useEffect(() => {
    let active = true
    fetchInvoices().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    const rows = result.rows.filter((invoice) => {
      const paidPaise = invoice.recordedPaise ?? 0
      const display = invoiceDisplayStatus(invoice, paidPaise)
      if (status === "overdue") {
        if (!invoiceIsOverdue(invoice, paidPaise, today)) return false
      } else if (status === "partially_paid" || status === "sent" || status === "paid") {
        if (display !== status) return false
      } else if (status !== "all" && invoice.status !== status) {
        return false
      }
      if (!needle) return true
      const project = invoice.project_id ? projectName(invoice.project) : ""
      return [invoice.invoice_number, invoice.client?.profile?.full_name, invoice.client?.profile?.email, project]
        .filter(Boolean)
        .join(" ")
        .toLowerCase()
        .includes(needle)
    })
    rows.sort((a, b) => compareInvoices(a, b, sort))
    return rows.map((invoice) => ({ ...invoice, overdue: invoiceIsOverdue(invoice, invoice.recordedPaise ?? 0, today) }))
  }, [query, result.rows, sort, status, today])

  const pageCount = Math.max(1, Math.ceil(visible.length / PAGE_SIZE))
  const currentPage = Math.min(page, pageCount - 1)
  const pageRows = visible.slice(currentPage * PAGE_SIZE, currentPage * PAGE_SIZE + PAGE_SIZE)
  const searching = query.trim().length > 0
  const filtering = status !== "all"
  const counts = countInvoices(result.rows)

  return (
    <div className="stack">
      <PageHeader
        title="Invoices"
        subtitle="Bills stored in Supabase. Counts use the invoices loaded on this page."
        actions={<PrimaryButton onClick={() => { setNotice(""); setCreating(true) }}>New invoice</PrimaryButton>}
      />
      {notice ? <p className="save-note">{notice}</p> : null}
      <section className="stat-grid" aria-label="Invoice summary">
        <StatCard icon={<IconInvoices />} label="Total invoices" value={summaryValue(result, counts.total)} hint={summaryHint(result, "Loaded invoices")} />
        <StatCard icon={<IconInvoices />} label="Draft invoices" value={summaryValue(result, counts.draft)} hint={summaryHint(result, "Loaded invoices with stored status draft")} />
        <StatCard icon={<IconInvoices />} label="Sent invoices" value={summaryValue(result, counts.sent)} hint={summaryHint(result, "Loaded invoices with stored status sent, including a remaining balance")} />
        <StatCard icon={<IconInvoices />} label="Paid invoices" value={summaryValue(result, counts.paid)} hint={summaryHint(result, "Loaded invoices with stored status paid")} />
      </section>
      <div className="toolbar">
        <SearchInput
          id="invoice-search"
          label="Search invoices"
          value={query}
          onChange={(value) => { setQuery(value); setPage(0) }}
          placeholder="Search by invoice number, client, or project"
        />
        <div className="filter">
          <label className="sr-only" htmlFor="invoice-status-filter">Status</label>
          <select id="invoice-status-filter" value={status} onChange={(event) => { setStatus(event.target.value); setPage(0) }}>
            <option value="all">All</option>
            <option value="draft">Draft</option>
            <option value="sent">Sent</option>
            <option value="partially_paid">Partially paid</option>
            <option value="paid">Paid</option>
            <option value="void">Void</option>
            <option value="overdue">Overdue</option>
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="invoice-sort">Sort</label>
          <select id="invoice-sort" value={sort} onChange={(event) => setSort(event.target.value)}>
            <option value="newest">Newest</option>
            <option value="oldest">Oldest</option>
            <option value="number">Invoice number</option>
            <option value="amount">Amount</option>
          </select>
        </div>
      </div>
      {result.status === "loading" ? <LoadingState label="Loading invoices" /> : null}
      {result.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Invoices could not be loaded" text={result.message} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title={emptyTitle(result.rows.length)} text={emptyText(result.rows.length, searching, filtering)} />
        </div>
      ) : null}
      {result.status === "ready" && pageRows.length > 0 ? <InvoiceRoster invoices={pageRows} /> : null}
      {creating ? (
        <InvoiceEditor
          onClose={() => setCreating(false)}
          onSaved={(message) => {
            setCreating(false)
            setNotice(message)
            toast.success(message)
            setResult((current) => ({ ...current, status: "loading" }))
            fetchInvoices().then(setResult)
          }}
        />
      ) : null}
      {result.status === "ready" && visible.length > PAGE_SIZE ? (
        <div className="form-actions">
          <button type="button" className="btn btn-secondary" disabled={currentPage === 0} onClick={() => setPage((value) => value - 1)}>Previous</button>
          <button type="button" className="btn btn-secondary" disabled={currentPage + 1 >= pageCount} onClick={() => setPage((value) => value + 1)}>Next</button>
        </div>
      ) : null}
    </div>
  )
}

function countInvoices(rows) {
  return {
    total: rows.length,
    draft: rows.filter((row) => row.status === "draft").length,
    sent: rows.filter((row) => row.status === "sent").length,
    paid: rows.filter((row) => row.status === "paid").length,
  }
}

function summaryValue(result, count) {
  if (result.status === "loading") return "…"
  if (result.status !== "ready") return "—"
  return String(count)
}

function summaryHint(result, readyHint) {
  if (result.status === "loading") return "Checking Supabase…"
  if (result.status !== "ready") return "The invoice count is not available."
  return readyHint
}

function emptyTitle(total) {
  return total === 0 ? "No invoices yet" : "No matches"
}

function emptyText(total, searching, filtering) {
  if (total === 0) return "No invoices are stored yet. This list stays empty until Supabase returns one."
  if (searching && filtering) return "No stored invoice matches that search and filter."
  if (searching) return "No stored invoice matches that search."
  return "No stored invoice matches that filter."
}

function compareInvoices(a, b, sort) {
  if (sort === "oldest") return String(a.created_at || "").localeCompare(String(b.created_at || ""))
  if (sort === "number") return String(a.invoice_number || "").localeCompare(String(b.invoice_number || ""))
  if (sort === "amount") return Number(a.total_amount || 0) - Number(b.total_amount || 0)
  return String(b.created_at || "").localeCompare(String(a.created_at || ""))
}

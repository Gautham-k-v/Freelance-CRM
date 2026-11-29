import { Link } from "react-router-dom"
import StatusBadge from "../StatusBadge.jsx"
import { projectName } from "../../lib/projectFields.js"
import { invoiceDisplayLabel, invoiceDisplayStatus } from "../../lib/invoicesApi.js"
import { formatDate, formatInr } from "../../utils/format.js"

export default function InvoiceRoster({ invoices }) {
  return (
    <>
      <div className="only-cards">
        {invoices.map((invoice) => (
          <article key={invoice.id} className="card record-card">
            <InvoiceFacts invoice={invoice} />
            <InvoiceActions invoice={invoice} />
          </article>
        ))}
      </div>
      <div className="only-table card">
        <table className="data">
          <thead>
            <tr>
              <th>Invoice number</th>
              <th>Client</th>
              <th>Project</th>
              <th>Issue date</th>
              <th>Due date</th>
              <th>Total amount</th>
              <th>Status</th>
              <th>Actions</th>
            </tr>
          </thead>
          <tbody>
            {invoices.map((invoice) => (
              <tr key={invoice.id}>
                <td>{invoice.invoice_number}</td>
                <td>
                  {clientName(invoice)}
                  <br />
                  <span className="stat-hint">{clientEmail(invoice)}</span>
                </td>
                <td>{projectLabel(invoice)}</td>
                <td>{invoice.issue_date ? formatDate(invoice.issue_date) : "—"}</td>
                <td>{invoice.due_date ? formatDate(invoice.due_date) : "—"}</td>
                <td>{formatInr(invoice.total_amount)}</td>
                <td><InvoiceStatus invoice={invoice} /></td>
                <td><InvoiceActions invoice={invoice} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}

function InvoiceFacts({ invoice }) {
  return (
    <>
      <div className="section-title">
        <h2>{invoice.invoice_number}</h2>
        <InvoiceStatus invoice={invoice} />
      </div>
      <p>{clientName(invoice)}</p>
      <p>{clientEmail(invoice)}</p>
      <p>{projectLabel(invoice)}</p>
      <p>
        {formatInr(invoice.total_amount)} · Issued {invoice.issue_date ? formatDate(invoice.issue_date) : "—"} · Due {invoice.due_date ? formatDate(invoice.due_date) : "—"}
      </p>
    </>
  )
}

function InvoiceStatus({ invoice }) {
  const label = invoiceDisplayLabel(invoiceDisplayStatus(invoice, invoice.recordedPaise ?? 0))
  return (
    <span className="card-actions">
      <StatusBadge status={label} />
      {invoice.overdue ? <StatusBadge status="Overdue" /> : null}
    </span>
  )
}

function InvoiceActions({ invoice }) {
  return (
    <div className="card-actions">
      <Link className="btn btn-secondary" to={`/invoices/${invoice.id}`}>View</Link>
      {invoice.status === "draft" ? (
        <>
          <Link className="btn btn-secondary" to={`/invoices/${invoice.id}/edit`}>Edit</Link>
          <button type="button" className="btn btn-ghost" disabled title="Invoice deletion is not available yet.">
            Delete
          </button>
        </>
      ) : null}
    </div>
  )
}

function clientName(invoice) {
  return invoice.client?.profile?.full_name || "Unnamed client"
}

function clientEmail(invoice) {
  return invoice.client?.profile?.email || "No email stored"
}

function projectLabel(invoice) {
  if (!invoice.project_id) return "No project"
  return projectName(invoice.project)
}

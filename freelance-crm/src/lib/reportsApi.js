import { loadAllSelect } from "./crmAccess.js"
import { moneyPaise, outstandingPaise, recordedPaise } from "./invoicesApi.js"

function inRange(value, from, to) {
  if (!from && !to) return true
  const key = String(value || "").slice(0, 10)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) return false
  if (from && key < from) return false
  if (to && key > to) return false
  return true
}

function rupees(paise) {
  return paise == null ? null : paise / 100
}

export function summarizeFinancialReports({
  invoices = [],
  payments = [],
  refunds = [],
  expenses = [],
  salary = [],
  from = "",
  to = "",
  today = "",
} = {}) {
  const voidInvoiceIds = new Set(invoices.filter((row) => row.status === "void").map((row) => row.id))
  const activeInvoices = invoices.filter((row) => row.status === "sent" || row.status === "paid")
  const billedInvoices = activeInvoices.filter((row) => inRange(row.issue_date, from, to))
  let billedPaise = 0
  for (const row of billedInvoices) {
    const cents = moneyPaise(row.total_amount)
    if (cents == null) return { status: "error", message: "A billed invoice total could not be read." }
    billedPaise += cents
  }

  const rangedPayments = payments.filter(
    (row) => row.status === "recorded" && !voidInvoiceIds.has(row.invoice_id) && inRange(row.paid_on, from, to),
  )
  const collectedPaise = recordedPaise(rangedPayments)
  if (collectedPaise == null) return { status: "error", message: "A recorded payment amount could not be read." }
  const refundedPaise = recordedPaise(
    refunds
      .filter((row) => row.status === "processed" && !voidInvoiceIds.has(row.invoice_id) && inRange(row.created_at, from, to))
      .map((row) => ({ ...row, status: "recorded" })),
  )
  if (refundedPaise == null) return { status: "error", message: "A processed refund amount could not be read." }
  const netCollectedPaise = Math.max(0, collectedPaise - refundedPaise)

  let outstandingPaiseTotal = 0
  let overduePaiseTotal = 0
  let overdueCount = 0
  for (const invoice of invoices.filter((row) => row.status === "sent")) {
    const paid = recordedPaise(payments.filter((row) => row.invoice_id === invoice.id))
    const refunded = recordedPaise(refunds.filter((row) => row.invoice_id === invoice.id && row.status === "processed").map((row) => ({ ...row, status: "recorded" })))
    const remaining = outstandingPaise(invoice.total_amount, paid == null || refunded == null ? null : Math.max(0, paid - refunded))
    if (remaining == null) return { status: "error", message: "An outstanding invoice balance could not be read." }
    if (remaining > 0) {
      outstandingPaiseTotal += remaining
      if (invoice.due_date && today && invoice.due_date < today) {
        overduePaiseTotal += remaining
        overdueCount += 1
      }
    }
  }

  let expensePaise = 0
  for (const row of expenses.filter((item) => inRange(item.expense_date, from, to))) {
    const cents = moneyPaise(row.amount)
    if (cents == null) return { status: "error", message: "An expense amount could not be read." }
    expensePaise += cents
  }

  let paidSalaryPaise = 0
  let pendingSalaryPaise = 0
  for (const row of salary) {
    const cents = moneyPaise(row.net_amount)
    if (cents == null) return { status: "error", message: "A salary amount could not be read." }
    if (row.status === "paid" && inRange(row.paid_on, from, to)) paidSalaryPaise += cents
    if (row.status === "pending" || row.status === "scheduled") pendingSalaryPaise += cents
  }

  const projects = new Map()
  for (const invoice of activeInvoices) {
    const billedInRange = inRange(invoice.issue_date, from, to)
    const billed = billedInRange ? moneyPaise(invoice.total_amount) : 0
    if (billed == null) return { status: "error", message: "A project invoice total could not be read." }
    const collected = recordedPaise(
      payments.filter((row) => row.invoice_id === invoice.id && row.status === "recorded" && inRange(row.paid_on, from, to)),
    )
    const refunded = recordedPaise(
      refunds.filter((row) => row.invoice_id === invoice.id && row.status === "processed" && inRange(row.created_at, from, to)).map((row) => ({ ...row, status: "recorded" })),
    )
    if (collected == null || refunded == null) return { status: "error", message: "A project payment amount could not be read." }
    const netCollected = Math.max(0, collected - refunded)
    if (!billedInRange && netCollected === 0) continue

    const key = invoice.project_id == null ? "none" : String(invoice.project_id)
    const current = projects.get(key) || {
      projectId: invoice.project_id,
      projectName: invoice.project?.name || "",
      billedPaise: 0,
      collectedPaise: 0,
    }
    if (!current.projectName && invoice.project?.name) current.projectName = invoice.project.name
    current.billedPaise += billed
    current.collectedPaise += netCollected
    projects.set(key, current)
  }

  return {
    status: "ready",
    message: "",
    billed: rupees(billedPaise),
    collected: rupees(netCollectedPaise),
    outstanding: rupees(outstandingPaiseTotal),
    overdueAmount: rupees(overduePaiseTotal),
    overdueCount,
    expenses: rupees(expensePaise),
    paidSalary: rupees(paidSalaryPaise),
    salaryObligations: rupees(pendingSalaryPaise),
    projects: [...projects.values()].map((row) => {
      const entry = {
        projectId: row.projectId,
        billed: rupees(row.billedPaise),
        collected: rupees(row.collectedPaise),
      }
      if (row.projectName) entry.projectName = row.projectName
      return entry
    }),
  }
}

export async function fetchFinancialReports({ from = "", to = "" } = {}) {
  const today = new Date()
  const todayKey = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, "0")}-${String(today.getDate()).padStart(2, "0")}`
  const [invoices, payments, refunds, expenses, salary] = await Promise.all([
    loadAllSelect("invoices", "id, project_id, status, issue_date, due_date, total_amount, project:projects(name)"),
    loadAllSelect("invoice_payments", "id, invoice_id, amount, status, paid_on"),
    loadAllSelect("payment_refunds", "id, invoice_id, amount, status, created_at"),
    loadAllSelect("expenses", "id, amount, expense_date", "expense_date"),
    loadAllSelect("salary_records", "id, net_amount, status, paid_on", "period_start"),
  ])
  const failed = [invoices, payments, refunds, expenses, salary].find((result) => result.status !== "ready")
  if (failed) return { status: "error", message: failed.message || "Financial records could not be loaded." }
  const refundRows = refunds.status === "ready" ? refunds.rows : []
  return summarizeFinancialReports({
    invoices: invoices.rows,
    payments: payments.rows,
    refunds: refundRows,
    expenses: expenses.rows,
    salary: salary.rows,
    from,
    to,
    today: todayKey,
  })
}

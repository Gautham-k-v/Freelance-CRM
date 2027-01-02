import { moneyPaise, outstandingPaise, recordedPaise } from "./invoicesApi.js"
import { humanStatus } from "./projectFields.js"
import { supabase } from "./supabase.js"

const PAGE = 200

function inRange(value, from, to) {
  if (!from && !to) return true
  const key = String(value || "").slice(0, 10)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) return false
  if (from && key < from) return false
  if (to && key > to) return false
  return true
}

async function loadAll(table, columns, orderColumn = "created_at") {
  if (!supabase) return { status: "error", rows: [], message: "Supabase is not connected." }
  const rows = []
  let from = 0
  for (;;) {
    const page = await supabase
      .from(table)
      .select(columns)
      .order(orderColumn, { ascending: false })
      .range(from, from + PAGE - 1)
    if (page.error) return { status: "error", rows: [], message: `${table} could not be loaded.` }
    const batch = page.data ?? []
    rows.push(...batch)
    if (batch.length < PAGE) return { status: "ready", rows, message: "" }
    from += PAGE
  }
}

function rupees(paise) {
  return paise == null ? null : paise / 100
}

export function summarizeDashboard({
  clients = [],
  developers = [],
  employers = [],
  projects = [],
  tasks = [],
  invoices = [],
  payments = [],
  refunds = [],
  expenses = [],
  salary = [],
  updates = [],
  leads = [],
  from = "",
  to = "",
  today = "",
} = {}) {
  const activeProjects = projects.filter((row) => row.status === "in_progress" || row.status === "pending")
  const completedProjects = projects.filter((row) => row.status === "completed" || row.status === "done")
  const pendingTasks = tasks.filter((row) => row.status !== "completed")
  const overdueTasks = pendingTasks.filter((row) => row.due_date && today && row.due_date < today)

  const billedInvoices = invoices.filter((row) => row.status === "sent" || row.status === "paid")
  const rangedInvoices = billedInvoices.filter((row) => inRange(row.issue_date, from, to))
  let billedPaise = 0
  for (const row of rangedInvoices) {
    const cents = moneyPaise(row.total_amount)
    if (cents == null) return { status: "error", message: "A billed invoice total could not be read." }
    billedPaise += cents
  }

  const voidInvoiceIds = new Set(invoices.filter((row) => row.status === "void").map((row) => row.id))
  const rangedPayments = payments.filter(
    (row) => row.status === "recorded" && !voidInvoiceIds.has(row.invoice_id) && inRange(row.paid_on, from, to),
  )
  const collectedPaise = recordedPaise(rangedPayments)
  if (collectedPaise == null) return { status: "error", message: "A recorded payment amount could not be read." }
  const refundedPaise = recordedPaise(
    refunds
      .filter((row) => row.status === "processed" && !voidInvoiceIds.has(row.invoice_id) && inRange(String(row.created_at || "").slice(0, 10), from, to))
      .map((row) => ({ ...row, status: "recorded", paid_on: row.created_at })),
  )
  if (refundedPaise == null) return { status: "error", message: "A processed refund amount could not be read." }
  const netCollectedPaise = Math.max(0, collectedPaise - refundedPaise)

  const openInvoices = invoices.filter((row) => row.status === "sent")
  let outstandingPaiseTotal = 0
  let overdueInvoiceCount = 0
  for (const invoice of openInvoices) {
    const paid = recordedPaise(payments.filter((row) => row.invoice_id === invoice.id))
    const refunded = recordedPaise(refunds.filter((row) => row.invoice_id === invoice.id && row.status === "processed").map((row) => ({ ...row, status: "recorded" })))
    const remaining = outstandingPaise(invoice.total_amount, paid == null || refunded == null ? null : Math.max(0, paid - refunded))
    if (remaining == null) return { status: "error", message: "An outstanding invoice balance could not be read." }
    if (remaining > 0) {
      outstandingPaiseTotal += remaining
      if (invoice.due_date && today && invoice.due_date < today) overdueInvoiceCount += 1
    }
  }

  const rangedExpenses = expenses.filter((row) => inRange(row.expense_date, from, to))
  let expensePaise = 0
  for (const row of rangedExpenses) {
    const cents = moneyPaise(row.amount)
    if (cents == null) return { status: "error", message: "An expense amount could not be read." }
    expensePaise += cents
  }

  const pendingSalary = salary.filter((row) => row.status === "pending" || row.status === "scheduled")
  let salaryPaise = 0
  for (const row of pendingSalary) {
    const cents = moneyPaise(row.net_amount)
    if (cents == null) return { status: "error", message: "A salary amount could not be read." }
    salaryPaise += cents
  }

  const activity = [
    ...updates.map((row) => ({
      id: `update-${row.id}`,
      at: row.created_at,
      title: "Project update",
      detail: "Project update",
      href: row.project_id ? `/projects/${row.project_id}` : "/projects",
    })),
    ...invoices.map((row) => ({
      id: `invoice-${row.id}`,
      at: row.created_at,
      title: row.invoice_number || "Invoice",
      detail: `Invoice · ${humanStatus(row.status)}`,
      href: `/invoices/${row.id}`,
    })),
    ...tasks.map((row) => ({
      id: `task-${row.id}`,
      at: row.created_at,
      title: row.title || "Task",
      detail: `Task · ${humanStatus(row.status)}`,
      href: "/tasks",
    })),
    ...leads.map((row) => ({
      id: `lead-${row.id}`,
      at: row.created_at,
      title: row.name || "Lead",
      detail: "Lead",
      href: "/leads",
    })),
  ]
    .filter((row) => inRange(row.at, from, to))
    .sort((left, right) => String(right.at || "").localeCompare(String(left.at || "")))
    .slice(0, 8)

  const upcomingDeadlines = projects
    .filter((row) => {
      if (row.status === "completed" || row.status === "done" || row.status === "cancelled") return false
      const key = String(row.deadline || "").slice(0, 10)
      if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) return false
      return !today || key >= today
    })
    .sort((left, right) => String(left.deadline || "").localeCompare(String(right.deadline || "")))
    .slice(0, 5)

  return {
    status: "ready",
    message: "",
    clients: clients.length,
    developers: developers.length,
    employers: employers.length,
    activeProjects: activeProjects.length,
    completedProjects: completedProjects.length,
    pendingTasks: pendingTasks.length,
    overdueTasks: overdueTasks.length,
    billed: rupees(billedPaise),
    collected: rupees(netCollectedPaise),
    outstanding: rupees(outstandingPaiseTotal),
    overdueInvoices: overdueInvoiceCount,
    expenses: rupees(expensePaise),
    salaryObligations: rupees(salaryPaise),
    activity,
    recentProjects: projects.slice(0, 5),
    recentClients: clients.slice(0, 5),
    upcomingDeadlines,
  }
}

export async function fetchDashboardSummary({ from = "", to = "" } = {}) {
  const today = new Date()
  const todayKey = `${today.getFullYear()}-${String(today.getMonth() + 1).padStart(2, "0")}-${String(today.getDate()).padStart(2, "0")}`
  const [
    clients,
    developers,
    employers,
    projects,
    tasks,
    invoices,
    payments,
    refunds,
    expenses,
    salary,
    updates,
    leads,
  ] = await Promise.all([
    loadAll("clients", "id, user_id, created_at, profile:profiles!clients_user_id_fkey (full_name, email, status)"),
    loadAll("employees", "user_id, created_at"),
    loadAll("employers", "user_id, created_at"),
    loadAll("projects", "id, name, status, deadline, created_at"),
    loadAll("tasks", "id, title, status, due_date, created_at"),
    loadAll("invoices", "id, invoice_number, status, issue_date, due_date, total_amount, created_at"),
    loadAll("invoice_payments", "id, invoice_id, amount, status, paid_on, created_at"),
    loadAll("payment_refunds", "id, invoice_id, amount, status, created_at"),
    loadAll("expenses", "id, amount, expense_date, created_at"),
    loadAll("salary_records", "id, net_amount, status, created_at"),
    loadAll("project_updates", "id, project_id, created_at"),
    loadAll("leads", "id, name, created_at"),
  ])

  const failed = [clients, developers, employers, projects, tasks, invoices, payments, refunds, expenses, salary, updates, leads]
    .find((result) => result.status !== "ready")
  if (failed) return { status: "error", message: failed.message || "Dashboard records could not be loaded." }

  return summarizeDashboard({
    clients: clients.rows,
    developers: developers.rows,
    employers: employers.rows,
    projects: projects.rows,
    tasks: tasks.rows,
    invoices: invoices.rows,
    payments: payments.rows,
    refunds: refunds.rows,
    expenses: expenses.rows,
    salary: salary.rows,
    updates: updates.rows,
    leads: leads.rows,
    from,
    to,
    today: todayKey,
  })
}

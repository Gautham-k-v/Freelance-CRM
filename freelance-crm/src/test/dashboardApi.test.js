import { describe, expect, it } from "vitest"
import { summarizeDashboard } from "../lib/dashboardApi.js"

describe("summarizeDashboard", () => {
  it("distinguishes billed, collected, outstanding, and expenses", () => {
    const summary = summarizeDashboard({
      clients: [{ user_id: "c1" }],
      developers: [{ user_id: "d1" }],
      employers: [{ user_id: "e1" }],
      projects: [
        { id: 1, status: "in_progress" },
        { id: 2, status: "completed" },
      ],
      tasks: [
        { id: "t1", status: "todo", due_date: "2026-01-01", title: "Open", created_at: "2026-12-01" },
        { id: "t2", status: "completed", due_date: "2026-01-01", title: "Done", created_at: "2026-12-02" },
      ],
      invoices: [
        { id: "i1", invoice_number: "INV-1", status: "sent", issue_date: "2026-12-01", due_date: "2026-12-10", total_amount: "100.00", created_at: "2026-12-01" },
        { id: "i2", invoice_number: "INV-2", status: "draft", issue_date: "2026-12-01", due_date: "2026-12-10", total_amount: "50.00", created_at: "2026-12-01" },
        { id: "i3", invoice_number: "INV-3", status: "void", issue_date: "2026-12-01", due_date: "2026-12-10", total_amount: "80.00", created_at: "2026-12-01" },
      ],
      payments: [
        { id: "p1", invoice_id: "i1", amount: "40.00", status: "recorded", paid_on: "2026-12-05" },
        { id: "p2", invoice_id: "i1", amount: "10.00", status: "void", paid_on: "2026-12-06" },
      ],
      expenses: [{ id: "x1", amount: "12.50", expense_date: "2026-12-04" }],
      salary: [{ id: "s1", net_amount: "200.00", status: "pending" }],
      updates: [{ id: "u1", project_id: 1, title: "Kickoff", created_at: "2026-12-03" }],
      leads: [{ id: 2, name: "Lead", created_at: "2026-12-02" }],
      today: "2026-12-29",
    })

    expect(summary.status).toBe("ready")
    expect(summary.activeProjects).toBe(1)
    expect(summary.completedProjects).toBe(1)
    expect(summary.pendingTasks).toBe(1)
    expect(summary.overdueTasks).toBe(1)
    expect(summary.billed).toBe(100)
    expect(summary.collected).toBe(40)
    expect(summary.outstanding).toBe(60)
    expect(summary.overdueInvoices).toBe(1)
    expect(summary.expenses).toBe(12.5)
    expect(summary.salaryObligations).toBe(200)
    expect(summary.activity.map((row) => row.title)).toEqual(["Project update", "Done", "Lead", "INV-1", "INV-2", "INV-3", "Open"])
    expect(summary.activity.some((row) => /message|conversation/i.test(row.detail))).toBe(false)
  })

  it("applies date-range filters to money and activity", () => {
    const summary = summarizeDashboard({
      invoices: [
        { id: "i1", invoice_number: "INV-1", status: "sent", issue_date: "2026-11-01", due_date: "2026-11-10", total_amount: "100.00", created_at: "2026-11-01" },
        { id: "i2", invoice_number: "INV-2", status: "paid", issue_date: "2026-12-01", due_date: "2026-12-10", total_amount: "70.00", created_at: "2026-12-01" },
      ],
      payments: [
        { id: "p1", invoice_id: "i2", amount: "70.00", status: "recorded", paid_on: "2026-12-02" },
      ],
      expenses: [
        { id: "x1", amount: "5.00", expense_date: "2026-11-15" },
        { id: "x2", amount: "9.00", expense_date: "2026-12-15" },
      ],
      from: "2026-12-01",
      to: "2026-12-31",
      today: "2026-12-29",
    })
    expect(summary.billed).toBe(70)
    expect(summary.collected).toBe(70)
    expect(summary.expenses).toBe(9)
  })

  it("retains unreversed recorded cash even on voided invoices while excluding void totals from billed/outstanding, and computes sorted active upcoming deadlines (DEF-17B-04, DEF-17B-09 reconciliation)", () => {
    const summary = summarizeDashboard({
      projects: [
        { id: 1, name: "Completed Soon", status: "completed", deadline: "2027-01-05" },
        { id: 2, name: "Past Due", status: "in_progress", deadline: "2026-12-20" },
        { id: 3, name: "Later", status: "in_progress", deadline: "2027-03-01" },
        { id: 4, name: "No Date", status: "in_progress", deadline: null },
        { id: 5, name: "Mid", status: "pending", deadline: "2027-02-01" },
        { id: 6, name: "Nearest Outside Top 5", status: "in_progress", deadline: "2027-01-10" },
      ],
      invoices: [
        { id: "i-active", invoice_number: "INV-A", status: "sent", issue_date: "2027-01-01", due_date: "2027-01-20", total_amount: "1000.00", created_at: "2027-01-01" },
        { id: "i-void", invoice_number: "INV-V", status: "void", issue_date: "2027-01-01", due_date: "2027-01-20", total_amount: "400.00", created_at: "2027-01-01" },
      ],
      payments: [
        { id: "p-active", invoice_id: "i-active", amount: "300.00", status: "recorded", paid_on: "2027-01-02" },
        { id: "p-void-inv", invoice_id: "i-void", amount: "400.00", status: "recorded", paid_on: "2027-01-02" },
        { id: "p-void-entry", invoice_id: "i-void", amount: "150.00", status: "void", paid_on: "2027-01-02" },
      ],
      today: "2027-01-02",
    })

    expect(summary.status).toBe("ready")
    expect(summary.billed).toBe(1000)
    expect(summary.collected).toBe(700)
    expect(summary.outstanding).toBe(700)
    expect(summary.upcomingDeadlines.map((row) => row.id)).toEqual([6, 5, 3])
  })
})

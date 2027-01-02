import { describe, expect, it } from "vitest"
import { summarizeFinancialReports } from "../lib/reportsApi.js"

describe("summarizeFinancialReports", () => {
  it("keeps billed, collected, outstanding, expenses, and salary separate", () => {
    const summary = summarizeFinancialReports({
      invoices: [
        { id: "i1", project_id: 1, status: "sent", issue_date: "2026-12-01", due_date: "2026-12-10", total_amount: "100.00" },
        { id: "i2", project_id: 2, status: "paid", issue_date: "2026-12-02", due_date: "2026-12-12", total_amount: "50.00" },
        { id: "i3", project_id: 1, status: "draft", issue_date: "2026-12-03", due_date: "2026-12-13", total_amount: "80.00" },
        { id: "i4", project_id: 1, status: "void", issue_date: "2026-12-04", due_date: "2026-12-14", total_amount: "40.00" },
      ],
      payments: [
        { id: "p1", invoice_id: "i1", amount: "25.00", status: "recorded", paid_on: "2026-12-05" },
        { id: "p2", invoice_id: "i2", amount: "50.00", status: "recorded", paid_on: "2026-12-06" },
        { id: "p3", invoice_id: "i1", amount: "10.00", status: "void", paid_on: "2026-12-07" },
      ],
      refunds: [{ id: "r1", invoice_id: "i1", amount: "5.00", status: "processed", created_at: "2026-12-10" }],
      expenses: [{ id: "x1", amount: "12.50", expense_date: "2026-12-08" }],
      salary: [
        { id: "s1", net_amount: "200.00", status: "paid", paid_on: "2026-12-09" },
        { id: "s2", net_amount: "75.00", status: "pending", paid_on: null },
      ],
      today: "2026-12-29",
    })

    expect(summary.status).toBe("ready")
    expect(summary.billed).toBe(150)
    expect(summary.collected).toBe(70)
    expect(summary.outstanding).toBe(80)
    expect(summary.overdueAmount).toBe(80)
    expect(summary.overdueCount).toBe(1)
    expect(summary.expenses).toBe(12.5)
    expect(summary.paidSalary).toBe(200)
    expect(summary.salaryObligations).toBe(75)
    expect(summary.projects).toEqual([
      { projectId: 1, billed: 100, collected: 20 },
      { projectId: 2, billed: 50, collected: 50 },
    ])
  })

  it("retains unreversed recorded cash on voided invoices without counting void totals as billed, and includes cross-month collections in project revenue (DEF-17B-02, DEF-17B-09 reconciliation)", () => {
    const summary = summarizeFinancialReports({
      invoices: [
        { id: "i-dec", project_id: 7, project: { name: "Alpha Platform" }, status: "paid", issue_date: "2026-12-20", due_date: "2027-01-10", total_amount: "11800.00" },
        { id: "i-void", project_id: 7, project: { name: "Alpha Platform" }, status: "void", issue_date: "2027-01-01", due_date: "2027-01-15", total_amount: "4000.00" },
      ],
      payments: [
        { id: "p-jan", invoice_id: "i-dec", amount: "11800.00", status: "recorded", paid_on: "2027-01-02" },
        { id: "p-void-inv", invoice_id: "i-void", amount: "4000.00", status: "recorded", paid_on: "2027-01-02" },
        { id: "p-void-entry", invoice_id: "i-void", amount: "500.00", status: "void", paid_on: "2027-01-02" },
      ],
      from: "2027-01-01",
      to: "2027-01-31",
      today: "2027-01-02",
    })

    expect(summary.status).toBe("ready")
    expect(summary.billed).toBe(0)
    expect(summary.collected).toBe(15800)
    expect(summary.projects).toEqual([
      { projectId: 7, projectName: "Alpha Platform", billed: 0, collected: 15800 },
    ])
  })
})

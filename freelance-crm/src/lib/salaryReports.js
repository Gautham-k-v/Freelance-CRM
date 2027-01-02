import { supabase } from "./supabase.js"

const SALARY_SUMMARY_PAGE = 1000

function inDateRange(value, from, to) {
  if (!from && !to) return true
  const key = String(value || "").slice(0, 10)
  if (!/^\d{4}-\d{2}-\d{2}$/.test(key)) return false
  if (from && key < from) return false
  if (to && key > to) return false
  return true
}

export async function fetchSalarySummary({ from: rangeFrom = "", to: rangeTo = "" } = {}) {
  if (!supabase) return salaryError("Supabase is not connected.")

  let paidCents = 0
  let pendingCents = 0
  let scheduledCents = 0
  let recordCount = 0
  let skippedPaidDates = 0
  let from = 0
  const paidMonthCents = new Map()
  const seenOffsets = new Set()

  for (;;) {
    if (seenOffsets.has(from)) return salaryError("The salary summary could not be loaded.")
    seenOffsets.add(from)

    const page = await supabase
      .from("salary_records")
      .select("status, net_amount, paid_on, period_start, period_end")
      .order("id", { ascending: true })
      .range(from, from + SALARY_SUMMARY_PAGE - 1)

    if (page.error) return salaryError(salarySummaryProblem(page.error))

    const rows = page.data ?? []
    for (const row of rows) {
      const counted = countSalaryRow(row, rangeFrom, rangeTo)
      if (!counted.ok) return salaryError(counted.message)
      paidCents += counted.paidCents
      pendingCents += counted.pendingCents
      scheduledCents += counted.scheduledCents
      recordCount += counted.recordCount
      if (counted.monthKey) {
        paidMonthCents.set(counted.monthKey, (paidMonthCents.get(counted.monthKey) || 0) + counted.paidCents)
      } else if (counted.skippedPaidDate) {
        skippedPaidDates += 1
      }
    }

    if (rows.length < SALARY_SUMMARY_PAGE) {
      return {
        status: "ready",
        paidSalary: paidCents / 100,
        pendingSalary: pendingCents / 100,
        scheduledSalary: scheduledCents / 100,
        recordCount,
        paidMonths: paidMonthList(paidMonthCents),
        warning: paidDateWarning(skippedPaidDates),
        message: "",
      }
    }

    from += SALARY_SUMMARY_PAGE
  }
}

function countSalaryRow(row, rangeFrom = "", rangeTo = "") {
  const empty = { ok: true, paidCents: 0, pendingCents: 0, scheduledCents: 0, recordCount: 0, monthKey: "", skippedPaidDate: false }
  if (row?.status === "cancelled") return empty
  const cents = salaryCents(row?.net_amount)
  if (cents == null) return { ok: false, message: "A salary amount could not be read." }
  if (row.status === "paid") {
    if ((rangeFrom || rangeTo) && !inDateRange(row.paid_on, rangeFrom, rangeTo)) return empty
    const monthKey = salaryMonth(row.paid_on)
    return { ...empty, paidCents: cents, recordCount: 1, monthKey, skippedPaidDate: !monthKey }
  }
  if (row.status === "pending") return { ...empty, pendingCents: cents, recordCount: 1 }
  if (row.status === "scheduled") return { ...empty, scheduledCents: cents, recordCount: 1 }
  return { ok: false, message: "A salary record status could not be read." }
}

function salaryMonth(value) {
  const match = /^(\d{4})-(\d{2})/.exec(String(value || ""))
  if (!match) return ""
  const month = Number(match[2])
  if (month < 1 || month > 12) return ""
  return `${match[1]}-${match[2]}`
}

function paidMonthList(monthCents) {
  return [...monthCents.entries()]
    .sort(([left], [right]) => left.localeCompare(right))
    .map(([key, cents]) => ({ key, label: salaryMonthLabel(key), amount: cents / 100 }))
}

function salaryMonthLabel(key) {
  const [year, month] = key.split("-")
  return new Intl.DateTimeFormat("en-US", { month: "short", year: "numeric" }).format(new Date(Number(year), Number(month) - 1, 1))
}

function paidDateWarning(count) {
  if (count === 0) return ""
  if (count === 1) return "A paid salary record with an unreadable payment date was left out of the monthly totals."
  return "Paid salary records with unreadable payment dates were left out of the monthly totals."
}

function salaryCents(value) {
  const number = Number(value)
  if (!Number.isFinite(number)) return null
  return Math.round(number * 100)
}

function salaryError(message) {
  return {
    status: "error",
    paidSalary: null,
    pendingSalary: null,
    scheduledSalary: null,
    recordCount: null,
    paidMonths: [],
    warning: "",
    message,
  }
}

function salarySummaryProblem(error) {
  const text = `${error?.code || ""} ${error?.message || ""}`
  if (error?.code === "42501") return "This account cannot read salary records."
  if (error?.code === "PGRST205" || error?.code === "42P01" || /could not find the table/i.test(text)) {
    return "Salary records are not available."
  }
  return "The salary summary could not be loaded."
}

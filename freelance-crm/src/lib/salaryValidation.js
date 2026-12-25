import { PAY_TYPES, labelFor } from "./developerValidation.js"
import { EXPENSE_PAYMENT_METHODS, paymentMethodLabel } from "./expenseValidation.js"
import { localDateKey } from "./invoicesApi.js"

export const SALARY_PAY_TYPES = PAY_TYPES

export const SALARY_PAYMENT_METHODS = EXPENSE_PAYMENT_METHODS

export const SALARY_STATUSES = [
  ["pending", "Pending"],
  ["scheduled", "Scheduled"],
  ["paid", "Paid"],
]

const MAX_AMOUNT_CENTS = 999999999999
const DATE_KEY = /^\d{4}-\d{2}-\d{2}$/
const MONTH_KEY = /^\d{4}-\d{2}$/

export function emptySalaryForm() {
  return {
    employeeUserId: "",
    payType: "",
    month: "",
    periodStart: "",
    periodEnd: "",
    grossAmount: "",
    bonus: "",
    deduction: "",
    status: "pending",
    paidOn: "",
    paymentMethod: "",
    notes: "",
  }
}

export function salaryFormFromRow(row) {
  const periodStart = row?.period_start || ""
  const payType = row?.pay_type || ""
  return {
    employeeUserId: row?.employee_user_id || "",
    payType,
    month: payType === "monthly" ? periodStart.slice(0, 7) : "",
    periodStart,
    periodEnd: row?.period_end || "",
    grossAmount: moneyInput(row?.gross_amount),
    bonus: moneyInput(row?.bonus),
    deduction: moneyInput(row?.deduction),
    status: row?.status || "pending",
    paidOn: row?.paid_on || "",
    paymentMethod: row?.payment_method || "",
    notes: row?.notes || "",
  }
}

export function salaryMonthPeriod(month) {
  if (!MONTH_KEY.test(month || "")) return null
  const [year, monthNumber] = month.split("-").map(Number)
  if (monthNumber < 1 || monthNumber > 12) return null
  const start = new Date(year, monthNumber - 1, 1)
  const end = new Date(year, monthNumber, 0)
  return {
    periodStart: localDateKey(start),
    periodEnd: localDateKey(end),
  }
}

export function previewSalaryNet(form) {
  const gross = amountCents(form?.grossAmount, true)
  const bonus = amountCents(form?.bonus, false)
  const deduction = amountCents(form?.deduction, false)
  if (gross.error || bonus.error || deduction.error) return null
  return (gross.cents + bonus.cents - deduction.cents) / 100
}

export function validateSalaryForm(form) {
  const errors = {}
  if (!String(form?.employeeUserId || "").trim()) errors.employeeUserId = "Choose an employee."

  if (!SALARY_PAY_TYPES.some(([value]) => value === form?.payType)) {
    errors.payType = "Choose monthly, hourly, or per project."
  }

  const period = salaryPeriod(form)
  if (period.error) errors.period = period.error

  const gross = amountCents(form?.grossAmount, true)
  const bonus = amountCents(form?.bonus, false)
  const deduction = amountCents(form?.deduction, false)
  if (gross.error) errors.grossAmount = gross.error
  if (bonus.error) errors.bonus = bonus.error
  if (deduction.error) errors.deduction = deduction.error
  if (!gross.error && !bonus.error && !deduction.error) {
    const netCents = gross.cents + bonus.cents - deduction.cents
    if (netCents < 0) errors.deduction = "Deduction cannot be greater than the gross amount plus bonus."
    else if (netCents > MAX_AMOUNT_CENTS) errors.grossAmount = "The salary total cannot exceed 9,999,999,999.99."
  }

  if (form?.status === "cancelled") {
    errors.status = "Cancel an existing salary record instead of creating a cancelled one."
  } else if (!SALARY_STATUSES.some(([value]) => value === form?.status)) {
    errors.status = "Choose pending, scheduled, or paid."
  }

  const paidOn = String(form?.paidOn || "").trim()
  const paymentMethod = String(form?.paymentMethod || "").trim()
  if (form?.status === "paid") {
    if (!DATE_KEY.test(paidOn) || !isRealDate(paidOn)) errors.paidOn = "Choose the date this salary was paid."
    if (!SALARY_PAYMENT_METHODS.some(([value]) => value === paymentMethod)) {
      errors.paymentMethod = "Choose a payment method."
    }
  } else if (SALARY_STATUSES.some(([value]) => value === form?.status)) {
    if (paidOn) errors.paidOn = "Leave the payment date empty until the salary is paid."
    if (paymentMethod) errors.paymentMethod = "Leave the payment method empty until the salary is paid."
  }

  if (String(form?.notes || "").trim().length > 1000) errors.notes = "Notes must be 1000 characters or fewer."
  return errors
}

export function validateSalaryNotes(notes) {
  if (String(notes || "").trim().length > 1000) return "Notes must be 1000 characters or fewer."
  return ""
}

export function salaryPayload(form) {
  const period = salaryPeriod(form)
  const gross = amountCents(form.grossAmount, true)
  const bonus = amountCents(form.bonus, false)
  const deduction = amountCents(form.deduction, false)
  const paid = form.status === "paid"
  return {
    employee_user_id: String(form.employeeUserId).trim(),
    pay_type: form.payType,
    period_start: period.periodStart,
    period_end: period.periodEnd,
    gross_amount: centsToAmount(gross.cents),
    bonus: centsToAmount(bonus.cents),
    deduction: centsToAmount(deduction.cents),
    status: form.status,
    paid_on: paid ? String(form.paidOn).trim() : null,
    payment_method: paid ? String(form.paymentMethod).trim() : null,
    notes: String(form.notes || "").trim() || null,
  }
}

export function salaryPayTypeLabel(value) {
  return labelFor(SALARY_PAY_TYPES, value)
}

export function salaryStatusLabel(value) {
  return SALARY_STATUSES.find(([key]) => key === value)?.[1] || value || "Unknown"
}

export function salaryPaymentMethodLabel(value) {
  return paymentMethodLabel(value)
}

function salaryPeriod(form) {
  if (form?.payType === "monthly") {
    const month = String(form.month || "").trim()
    const derived = salaryMonthPeriod(month)
    if (!derived) return { error: "Choose a salary month." }
    const start = String(form.periodStart || "").trim()
    const end = String(form.periodEnd || "").trim()
    if ((start || end) && (start !== derived.periodStart || end !== derived.periodEnd)) {
      return { error: "A monthly salary record must cover the first day through the last day of that month." }
    }
    return derived
  }

  if (form?.payType !== "hourly" && form?.payType !== "per_project") return { error: "" }
  const start = String(form.periodStart || "").trim()
  const end = String(form.periodEnd || "").trim()
  if (!DATE_KEY.test(start) || !isRealDate(start)) return { error: "Choose the first day of the salary period." }
  if (!DATE_KEY.test(end) || !isRealDate(end)) return { error: "Choose the last day of the salary period." }
  if (end < start) return { error: "The period end cannot be before the period start." }
  return { periodStart: start, periodEnd: end }
}

function amountCents(value, required) {
  const text = String(value ?? "").trim()
  if (!text) {
    if (required) return { error: "Gross amount is required." }
    return { cents: 0 }
  }
  if (!/^\d+(\.\d{1,2})?$/.test(text)) {
    return { error: "Enter an amount that is zero or greater, with at most 2 decimal places." }
  }
  const cents = Math.round(Number(text) * 100)
  if (cents > MAX_AMOUNT_CENTS) return { error: "Amount cannot exceed 9,999,999,999.99." }
  return { cents }
}

function centsToAmount(cents) {
  return Math.round(cents) / 100
}

function moneyInput(value) {
  if (value == null || value === "") return ""
  return String(value)
}

function isRealDate(value) {
  const [year, month, day] = value.split("-").map(Number)
  const date = new Date(year, month - 1, day)
  return date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day
}

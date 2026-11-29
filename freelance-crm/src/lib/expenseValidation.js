import { localDateKey } from "./invoicesApi.js"

export const EXPENSE_CATEGORIES = [
  ["software", "Software"],
  ["equipment", "Equipment"],
  ["travel", "Travel"],
  ["contractor", "Contractor"],
  ["office", "Office"],
  ["marketing", "Marketing"],
  ["other", "Other"],
]

export const EXPENSE_PAYMENT_METHODS = [
  ["bank_transfer", "Bank transfer"],
  ["upi", "UPI"],
  ["cash", "Cash"],
  ["card", "Card"],
  ["cheque", "Cheque"],
  ["other", "Other"],
]

const MAX_AMOUNT_CENTS = 999999999999

export function emptyExpenseForm(today = localDateKey()) {
  return {
    title: "",
    description: "",
    amount: "",
    category: "",
    expenseDate: today,
    paymentMethod: "",
  }
}

export function expenseFormFromRow(row) {
  return {
    title: row.title || "",
    description: row.description || "",
    amount: row.amount == null ? "" : String(row.amount),
    category: row.category || "",
    expenseDate: row.expense_date || "",
    paymentMethod: row.payment_method || "",
  }
}

export function validateExpenseForm(form) {
  const errors = {}
  const title = form.title.trim()
  if (!title) errors.title = "Title is required."
  else if (title.length > 160) errors.title = "Title must be 160 characters or fewer."

  if (form.description.trim().length > 1000) errors.description = "Description must be 1000 characters or fewer."

  const amount = form.amount.trim()
  if (!amount) errors.amount = "Amount is required."
  else if (!/^\d+(\.\d{1,2})?$/.test(amount) || Number(amount) <= 0) {
    errors.amount = "Enter an amount greater than zero, with at most 2 decimal places."
  } else if (Math.round(Number(amount) * 100) > MAX_AMOUNT_CENTS) {
    errors.amount = "Amount cannot exceed 9,999,999,999.99."
  }

  if (!EXPENSE_CATEGORIES.some(([value]) => value === form.category)) errors.category = "Choose a category."
  if (!/^\d{4}-\d{2}-\d{2}$/.test(form.expenseDate) || !isRealDate(form.expenseDate)) {
    errors.expenseDate = "Choose a valid expense date."
  }
  if (form.paymentMethod && !EXPENSE_PAYMENT_METHODS.some(([value]) => value === form.paymentMethod)) {
    errors.paymentMethod = "Choose a payment method from the list."
  }
  return errors
}

export function expensePayload(form) {
  return {
    title: form.title.trim(),
    description: form.description.trim() || null,
    amount: Math.round(Number(form.amount) * 100) / 100,
    category: form.category,
    expense_date: form.expenseDate,
    payment_method: form.paymentMethod || null,
  }
}

export function categoryLabel(value) {
  return EXPENSE_CATEGORIES.find(([key]) => key === value)?.[1] || value || "No category stored"
}

export function paymentMethodLabel(value) {
  if (!value) return "No method stored"
  return EXPENSE_PAYMENT_METHODS.find(([key]) => key === value)?.[1] || value
}

function isRealDate(value) {
  const [year, month, day] = value.split("-").map(Number)
  const date = new Date(year, month - 1, day)
  return date.getFullYear() === year && date.getMonth() === month - 1 && date.getDate() === day
}

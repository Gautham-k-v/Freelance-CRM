export function formatMoney(amount) {
  return new Intl.NumberFormat("en-US", {
    style: "currency",
    currency: "USD",
    maximumFractionDigits: 0,
  }).format(amount)
}

export function formatInr(amount) {
  const number = Number(amount)
  if (!Number.isFinite(number)) return "—"
  return new Intl.NumberFormat("en-IN", {
    style: "currency",
    currency: "INR",
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  }).format(number)
}

function toDate(value) {
  if (value instanceof Date) return value
  const text = String(value)
  return new Date(text.includes("T") ? text : `${text}T00:00:00`)
}

export function formatDate(value) {
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    year: "numeric",
  }).format(toDate(value))
}

export function formatDateTime(value) {
  return new Intl.DateTimeFormat("en-US", {
    month: "short",
    day: "numeric",
    hour: "numeric",
    minute: "2-digit",
  }).format(new Date(value))
}

export function formatRelative(value) {
  const date = toDate(value)
  const diff = Date.now() - date.getTime()
  const day = 24 * 60 * 60 * 1000
  if (Number.isNaN(diff) || diff < 0) return formatDate(value)
  if (diff < day) return "Today"
  if (diff < 2 * day) return "Yesterday"
  if (diff < 7 * day) return `${Math.floor(diff / day)} days ago`
  return formatDate(value)
}

export function initials(name) {
  const parts = String(name || "")
    .trim()
    .split(/\s+/)
    .filter(Boolean)
  const letters = parts.slice(0, 2).map((part) => part[0].toUpperCase())
  return letters.join("") || "FC"
}

export function firstName(name) {
  return String(name || "").trim().split(/\s+/)[0] || "there"
}

const BADGE_KEYS = {
  New: "new",
  Contacted: "contacted",
  Qualified: "qualified",
  Proposal: "proposal",
  Won: "won",
  Lost: "lost",
  Active: "progress",
  Inactive: "hold",
  "Pending Verification": "pending",
  "Pending Approval": "review",
  Rejected: "lost",
  "To Do": "pending",
  "In progress": "progress",
  "In Progress": "progress",
  Review: "review",
  Completed: "completed",
  Blocked: "hold",
  Low: "neutral",
  Medium: "contacted",
  High: "review",
  Urgent: "overdue",
  "On hold": "hold",
  Paid: "paid",
  "Partially Paid": "review",
  Pending: "pending",
  Overdue: "overdue",
  Draft: "pending",
  Sent: "progress",
  Void: "hold",
  VOID: "hold",
  Preparing: "pending",
  Ready: "paid",
  Retrying: "review",
  "Needs attention": "overdue",
}

export function badgeClass(status) {
  return `badge badge-${BADGE_KEYS[status] || "neutral"}`
}

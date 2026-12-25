export const LEAD_STATUSES = [
  ["new", "New"],
  ["contacted", "Contacted"],
  ["qualified", "Qualified"],
  ["proposal", "Proposal"],
  ["won", "Won"],
  ["lost", "Lost"],
]

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const PHONE = /^[0-9+().\-\s]{7,20}$/
const MONEY = /^\d+(\.\d{1,2})?$/
const MAX_BUDGET_CENTS = 999999999999

export function emptyLeadForm() {
  return {
    name: "",
    companyName: "",
    email: "",
    phone: "",
    source: "",
    serviceRequired: "",
    budget: "",
    status: "new",
  }
}

export function leadFormFromRow(row) {
  return {
    name: row?.name || "",
    companyName: row?.company_name || "",
    email: row?.email || "",
    phone: row?.phone || "",
    source: row?.source || "",
    serviceRequired: row?.service_required || "",
    budget: row?.budget == null ? "" : String(row.budget),
    status: row?.status || "new",
  }
}

export function validateLeadForm(form) {
  const errors = {}
  const name = String(form.name || "").trim()
  if (!name) errors.name = "Name is required."
  else if (name.length > 200) errors.name = "Name must be 200 characters or fewer."

  const companyName = String(form.companyName || "").trim()
  if (companyName.length > 200) errors.companyName = "Company must be 200 characters or fewer."

  const email = String(form.email || "").trim()
  if (email && !EMAIL.test(email)) errors.email = "Enter a valid email address."
  else if (email.length > 254) errors.email = "Email must be 254 characters or fewer."

  const phone = String(form.phone || "").trim()
  if (phone && !PHONE.test(phone)) errors.phone = "Enter a phone number with 7 to 20 digits."

  const source = String(form.source || "").trim()
  if (source.length > 200) errors.source = "Source must be 200 characters or fewer."

  const serviceRequired = String(form.serviceRequired || "").trim()
  if (serviceRequired.length > 200) errors.serviceRequired = "Service required must be 200 characters or fewer."

  const budget = String(form.budget ?? "").trim()
  if (budget) {
    if (!MONEY.test(budget)) errors.budget = "Enter a budget of zero or greater, with at most 2 decimal places."
    else if (Math.round(Number(budget) * 100) > MAX_BUDGET_CENTS) errors.budget = "Budget cannot exceed 9,999,999,999.99."
  }

  if (!LEAD_STATUSES.some(([value]) => value === form.status)) errors.status = "Choose a status from the list."
  return errors
}

export function leadPayload(form) {
  const budget = String(form.budget ?? "").trim()
  return {
    name: String(form.name || "").trim(),
    company_name: String(form.companyName || "").trim() || null,
    email: String(form.email || "").trim() || null,
    phone: String(form.phone || "").trim() || null,
    source: String(form.source || "").trim() || null,
    service_required: String(form.serviceRequired || "").trim() || null,
    budget: budget ? Math.round(Number(budget) * 100) / 100 : null,
    status: form.status,
  }
}

export function leadStatusLabel(value) {
  return LEAD_STATUSES.find(([key]) => key === value)?.[1] || value || "No status stored"
}

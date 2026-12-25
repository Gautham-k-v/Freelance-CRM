export function emptyInvoiceLine() {
  return {
    key: crypto.randomUUID(),
    description: "",
    quantity: "1",
    unitPrice: "0",
  }
}

export function emptyInvoiceForm(today = localDateKey()) {
  return {
    clientUserId: "",
    projectId: "",
    issueDate: today,
    dueDate: addDays(today, 14),
    taxRate: "0",
    notes: "",
    items: [emptyInvoiceLine()],
  }
}

export function validateInvoiceForm(form, clients, projects) {
  const errors = {}
  if (!form.clientUserId || !clients.some((client) => client.user_id === form.clientUserId)) {
    errors.clientUserId = "Choose a client."
  }
  if (form.projectId && !projects.some((project) => String(project.id) === String(form.projectId))) {
    errors.projectId = "Choose a project that belongs to this client."
  }
  if (!form.issueDate) errors.issueDate = "Choose an issue date."
  if (!form.dueDate) errors.dueDate = "Choose a due date."
  else if (form.issueDate && form.dueDate < form.issueDate) errors.dueDate = "The due date cannot be earlier than the issue date."
  if (parseTaxRate(form.taxRate) == null) errors.taxRate = "Tax must be from 0 to 100, with up to 2 decimal places."

  const lines = {}
  let validLines = 0
  for (const item of form.items) {
    const line = {}
    const description = item.description.trim()
    if (description.length < 1 || description.length > 500) line.description = "Enter a description of 1 to 500 characters."
    if (parseQuantity(item.quantity) == null) line.quantity = "Quantity must be greater than zero, with up to 2 decimal places."
    if (parseUnitPrice(item.unitPrice) == null) line.unitPrice = "Unit price cannot be negative. Use up to 2 decimal places."
    if (Object.keys(line).length) lines[item.key] = line
    else validLines += 1
  }
  if (Object.keys(lines).length) errors.lines = lines
  if (validLines < 1) errors.items = "Add at least one complete line."
  return errors
}

export function invoicePreview(form) {
  let subtotalPaise = 0
  let validLines = 0
  const lines = form.items.map((item) => {
    const quantity = moneyPaiseFromInput(item.quantity, (paise) => paise > 0)
    const unitPrice = moneyPaiseFromInput(item.unitPrice, (paise) => paise >= 0)
    if (quantity == null || unitPrice == null) return { key: item.key, lineTotal: null }
    const lineTotal = linePaise(quantity, unitPrice)
    subtotalPaise += lineTotal
    validLines += 1
    return { key: item.key, lineTotal: rupeesFromPaise(lineTotal) }
  })
  if (!validLines) return { lines, subtotal: null, taxAmount: null, total: null }
  const taxRate = moneyPaiseFromInput(form.taxRate, (paise) => paise >= 0 && paise <= 10000)
  if (taxRate == null) return { lines, subtotal: rupeesFromPaise(subtotalPaise), taxAmount: null, total: null }
  const taxPaise = taxAmountPaise(subtotalPaise, taxRate)
  return {
    lines,
    subtotal: rupeesFromPaise(subtotalPaise),
    taxAmount: rupeesFromPaise(taxPaise),
    total: rupeesFromPaise(subtotalPaise + taxPaise),
  }
}

export function invoiceFormFromInvoice(invoice, items) {
  const lines = (items || []).filter((item) => item?.id).map((item) => ({
    key: item.id,
    id: item.id,
    description: item.description || "",
    quantity: decimalInput(item.quantity),
    unitPrice: decimalInput(item.unit_price),
  }))
  return {
    clientUserId: invoice.client_user_id || "",
    projectId: invoice.project_id ? String(invoice.project_id) : "",
    issueDate: invoice.issue_date || "",
    dueDate: invoice.due_date || "",
    taxRate: decimalInput(invoice.tax_rate ?? "0"),
    notes: invoice.notes || "",
    items: lines.length ? lines : [emptyInvoiceLine()],
  }
}

export function invoiceUpdatePayload(form, originalItemIds) {
  const known = new Set(originalItemIds || [])
  const projectId = form.projectId ? Number(form.projectId) : null
  if (projectId != null && !Number.isInteger(projectId)) return null
  if (parseTaxRate(form.taxRate) == null) return null

  const inserts = []
  const updates = []
  const keptIds = []
  for (const item of form.items) {
    const description = item.description.trim()
    const quantity = parseQuantity(item.quantity)
    const unitPrice = parseUnitPrice(item.unitPrice)
    if (quantity == null || unitPrice == null || description.length < 1 || description.length > 500) return null
    if (item.id) {
      if (!known.has(item.id) || keptIds.includes(item.id)) return null
      keptIds.push(item.id)
      updates.push({ id: item.id, description, quantity: item.quantity.trim(), unit_price: item.unitPrice.trim() })
    } else {
      inserts.push({ id: null, description, quantity: item.quantity.trim(), unit_price: item.unitPrice.trim() })
    }
  }
  if (inserts.length + updates.length < 1) return null
  return {
    invoice: {
      client_user_id: form.clientUserId,
      project_id: projectId,
      issue_date: form.issueDate,
      due_date: form.dueDate,
      tax_rate: parseTaxRate(form.taxRate),
      notes: form.notes.trim() || null,
    },
    items: [...updates, ...inserts],
  }
}

export function invoiceSavePayload(form) {
  const items = form.items.map((item) => ({
    description: item.description.trim(),
    quantity: parseQuantity(item.quantity),
    unit_price: parseUnitPrice(item.unitPrice),
  }))
  if (items.some((item) => item.quantity == null || item.unit_price == null || item.description.length < 1 || item.description.length > 500)) return null
  const projectId = form.projectId ? Number(form.projectId) : null
  if (projectId != null && !Number.isInteger(projectId)) return null
  if (parseTaxRate(form.taxRate) == null) return null
  return {
    invoice: {
      client_user_id: form.clientUserId,
      project_id: projectId,
      issue_date: form.issueDate,
      due_date: form.dueDate,
      tax_rate: parseTaxRate(form.taxRate),
      notes: form.notes.trim() || null,
      status: "draft",
    },
    items,
  }
}

export function defaultDueDate(issueDate) {
  if (!/^\d{4}-\d{2}-\d{2}$/.test(issueDate || "")) return ""
  return addDays(issueDate, 14)
}

function localDateKey(date = new Date()) {
  const month = String(date.getMonth() + 1).padStart(2, "0")
  const day = String(date.getDate()).padStart(2, "0")
  return `${date.getFullYear()}-${month}-${day}`
}

function addDays(dateKey, days) {
  const [year, month, day] = dateKey.split("-").map(Number)
  const date = new Date(year, month - 1, day)
  date.setDate(date.getDate() + days)
  return localDateKey(date)
}

function decimalInput(value) {
  const text = String(value ?? "").trim()
  if (/^\d+(\.\d{1,2})?$/.test(text)) return text
  const number = Number(text)
  if (!Number.isFinite(number) || number < 0) return ""
  return String(Math.round(number * 100) / 100)
}

function parseTaxRate(value) {
  return parseDecimal(value, (number) => number >= 0 && number <= 100)
}

function parseQuantity(value) {
  return parseDecimal(value, (number) => number > 0)
}

function parseUnitPrice(value) {
  return parseDecimal(value, (number) => number >= 0)
}

function parseDecimal(value, accept) {
  const text = String(value ?? "").trim()
  if (!/^\d+(\.\d{1,2})?$/.test(text)) return null
  const number = Number(text)
  if (!Number.isFinite(number) || !accept(number)) return null
  return number
}

export function paiseFromMoney(value) {
  if (value == null || value === "") return null
  if (typeof value === "number") return paiseFromNumber(value)
  const text = String(value).trim()
  if (!/^-?\d+(\.\d+)?$/.test(text)) return null
  return paiseFromDecimalText(text)
}

function moneyPaiseFromInput(value, accept) {
  const text = String(value ?? "").trim()
  if (!/^\d+(\.\d{1,2})?$/.test(text)) return null
  const paise = paiseFromDecimalText(text)
  if (paise == null || !accept(paise)) return null
  return paise
}

function paiseFromDecimalText(text) {
  const negative = text.startsWith("-")
  const [whole, fraction = ""] = (negative ? text.slice(1) : text).split(".")
  const digits = `${fraction}000`
  const cents = Number(whole) * 100 + Number(digits.slice(0, 2))
  if (!Number.isSafeInteger(cents)) return null
  const rounded = Number(digits[2]) >= 5 ? cents + 1 : cents
  return negative ? -rounded : rounded
}

function paiseFromNumber(value) {
  if (!Number.isFinite(value)) return null
  const negative = value < 0
  const absolute = Math.abs(value)
  const whole = Math.trunc(absolute)
  const millionths = Math.round((absolute - whole) * 1000000)
  const cents = whole * 100 + Math.trunc(millionths / 10000)
  const remainder = millionths % 10000
  const rounded = remainder >= 5000 ? cents + 1 : cents
  if (!Number.isSafeInteger(rounded)) return null
  return negative ? -rounded : rounded
}

function linePaise(quantityPaise, pricePaise) {
  return divideHalfAway(quantityPaise * pricePaise, 100)
}

function taxAmountPaise(subtotalPaise, ratePaise) {
  return divideHalfAway(subtotalPaise * ratePaise, 10000)
}

function divideHalfAway(numerator, denominator) {
  const negative = numerator < 0
  const absolute = Math.abs(numerator)
  const base = Math.trunc(absolute / denominator)
  const remainder = absolute % denominator
  const rounded = remainder * 2 >= denominator ? base + 1 : base
  return negative ? -rounded : rounded
}

function rupeesFromPaise(paise) {
  return Number((paise / 100).toFixed(2))
}

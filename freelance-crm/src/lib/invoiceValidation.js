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
  const lines = form.items.map((item) => {
    const quantity = parseQuantity(item.quantity)
    const unitPrice = parseUnitPrice(item.unitPrice)
    const lineTotal = quantity == null || unitPrice == null ? null : roundMoney(quantity * unitPrice)
    return { key: item.key, lineTotal }
  })
  const validTotals = lines.map((line) => line.lineTotal).filter((value) => value != null)
  const subtotal = validTotals.length ? roundMoney(validTotals.reduce((sum, value) => sum + value, 0)) : null
  const taxRate = parseTaxRate(form.taxRate)
  const taxAmount = subtotal == null || taxRate == null ? null : roundMoney(subtotal * taxRate / 100)
  const total = taxAmount == null ? null : roundMoney(subtotal + taxAmount)
  return { lines, subtotal, taxAmount, total }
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
      updates.push({ id: item.id, description, quantity, unit_price: unitPrice })
    } else {
      inserts.push({ description, quantity, unit_price: unitPrice })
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
      status: "draft",
    },
    inserts,
    updates,
    deletes: [...known].filter((id) => !keptIds.includes(id)),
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

function roundMoney(value) {
  return Math.round(value * 100) / 100
}

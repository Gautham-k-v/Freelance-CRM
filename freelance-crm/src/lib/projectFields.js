function value(row, keys) {
  for (const key of keys) {
    if (row?.[key] != null && row[key] !== "") return row[key]
  }
  return null
}

export function projectName(row) {
  return value(row, ["name", "title", "project_name"]) || (row?.id ? `Project ${row.id}` : "Project")
}

export function projectDescription(row) {
  return value(row, ["description", "details", "summary"])
}

export function projectScope(row) {
  return value(row, ["scope", "scope_of_work"])
}

export function projectStatus(row) {
  return value(row, ["status", "state", "stage"])
}

export function projectStart(row) {
  return value(row, ["start_date", "start", "started_at"])
}

export function projectDeadline(row) {
  return value(row, ["deadline", "due_date", "due_on", "expected_delivery"])
}

export function projectCreated(row) {
  return value(row, ["created_at"])
}

export function projectClientUser(row) {
  return value(row, ["client_user_id"])
}

export function projectEmployerUser(row) {
  return value(row, ["employer_user_id"])
}

export function projectBudget(row) {
  return value(row, ["budget"])
}

export function projectDeveloperUser(row) {
  return value(row, ["developer_user_id", "assigned_developer_id"])
}

export function progressPercent(row) {
  const raw = value(row, ["progress", "progress_percent", "percent_complete"])
  if (raw == null) return null
  const number = Number(raw)
  if (!Number.isFinite(number)) return null
  const percent = number > 0 && number < 1 ? number * 100 : number
  return Math.max(0, Math.min(100, Math.round(percent)))
}

export function storedProgress(value) {
  if (value == null || value === "") return "Not stored"
  const number = Number(value)
  return Number.isFinite(number) ? `${number}%` : "Not stored"
}

export function humanStatus(status) {
  if (status == null || status === "") return ""
  const text = String(status).replaceAll("_", " ")
  return text.charAt(0).toUpperCase() + text.slice(1)
}

export function isActiveStatus(status) {
  return /progress|active|ongoing/i.test(String(status || ""))
}

export function isCompleteStatus(status) {
  return /complete|done|delivered/i.test(String(status || ""))
}

export function isPendingStatus(status) {
  return /pending|hold|review|blocked/i.test(String(status || ""))
}

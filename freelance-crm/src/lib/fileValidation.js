const MAX_FILE_BYTES = 25 * 1024 * 1024

const ALLOWED_TYPES = [
  { mime: "application/pdf", extensions: ["pdf"] },
  { mime: "image/jpeg", extensions: ["jpg", "jpeg"] },
  { mime: "image/png", extensions: ["png"] },
  { mime: "image/webp", extensions: ["webp"] },
  { mime: "image/gif", extensions: ["gif"] },
  { mime: "application/msword", extensions: ["doc"] },
  { mime: "application/vnd.openxmlformats-officedocument.wordprocessingml.document", extensions: ["docx"] },
  { mime: "application/vnd.ms-excel", extensions: ["xls"] },
  { mime: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", extensions: ["xlsx"] },
  { mime: "application/vnd.ms-powerpoint", extensions: ["ppt"] },
  { mime: "application/vnd.openxmlformats-officedocument.presentationml.presentation", extensions: ["pptx"] },
  { mime: "application/zip", extensions: ["zip"] },
  { mime: "application/x-zip-compressed", extensions: ["zip"] },
]

const BLOCKED_EXTENSIONS = ["exe", "dll", "com", "bat", "cmd", "msi", "sh", "app", "scr", "html", "htm", "svg"]

const TYPE_MESSAGE = "This file type is not allowed. Use a PDF, image, Word document, spreadsheet, presentation, or ZIP file."
const NAME_MESSAGE = "This file name is not allowed. Executable and active-content extensions cannot be uploaded."
const DOUBLE_EXTENSION_MESSAGE = "This file name is not allowed. Use one approved extension, such as .pdf, .jpg, .png, .docx, or .zip."

const ALLOWED_EXTENSIONS = new Set(ALLOWED_TYPES.flatMap((item) => item.extensions))

export function projectFileAccept() {
  const extensions = [...new Set(ALLOWED_TYPES.flatMap((item) => item.extensions.map((extension) => `.${extension}`)))]
  const mimes = [...new Set(ALLOWED_TYPES.map((item) => item.mime))]
  return [...extensions, ...mimes].join(",")
}

function nameExtensions(name) {
  const parts = String(name || "").trim().toLowerCase().split(".")
  if (parts.length < 2 || !parts[0]) return []
  return parts.slice(1).filter(Boolean)
}

export function projectFileNameProblem(name) {
  const extensions = nameExtensions(name)
  if (!extensions.length) return TYPE_MESSAGE
  if (extensions.some((extension) => BLOCKED_EXTENSIONS.includes(extension))) return NAME_MESSAGE
  const recognized = extensions.filter((extension) => ALLOWED_EXTENSIONS.has(extension))
  if (recognized.length !== 1 || recognized[0] !== extensions[extensions.length - 1]) return DOUBLE_EXTENSION_MESSAGE
  return ""
}

export function validateProjectFile(file) {
  if (!file) return "Choose a file to upload."
  if (!Number.isFinite(file.size) || file.size < 0 || file.size > MAX_FILE_BYTES) {
    return "This file is larger than 25 MB. Choose a smaller file."
  }
  const nameProblem = projectFileNameProblem(file.name)
  if (nameProblem) return nameProblem
  const extension = nameExtensions(file.name).at(-1)
  const mime = String(file.type || "").trim().toLowerCase()
  const matched = ALLOWED_TYPES.some((item) => item.mime === mime && item.extensions.includes(extension))
  return matched ? "" : TYPE_MESSAGE
}

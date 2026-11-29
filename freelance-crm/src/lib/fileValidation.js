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

const TYPE_MESSAGE = "This file type is not allowed. Use a PDF, image, Word document, spreadsheet, presentation, or ZIP file."

export function projectFileAccept() {
  const extensions = [...new Set(ALLOWED_TYPES.flatMap((item) => item.extensions.map((extension) => `.${extension}`)))]
  const mimes = [...new Set(ALLOWED_TYPES.map((item) => item.mime))]
  return [...extensions, ...mimes].join(",")
}

function fileExtension(name) {
  const parts = String(name || "").toLowerCase().split(".")
  if (parts.length < 2) return ""
  return parts.pop()
}

export function validateProjectFile(file) {
  if (!file) return "Choose a file to upload."
  if (!Number.isFinite(file.size) || file.size > MAX_FILE_BYTES) {
    return "This file is larger than 25 MB. Choose a smaller file."
  }
  const mime = String(file.type || "").trim().toLowerCase()
  if (!mime || mime === "application/octet-stream") {
    return ALLOWED_TYPES.some((item) => item.extensions.includes(fileExtension(file.name))) ? "" : TYPE_MESSAGE
  }
  if (mime === "image/jpg" || mime === "image/pjpeg") return ""
  return ALLOWED_TYPES.some((item) => item.mime === mime) ? "" : TYPE_MESSAGE
}

import { projectFileNameProblem, validateProjectFile } from "./fileValidation.js"
import { supabase } from "./supabase.js"

const BUCKET = "project-files"
const SIGNED_URL_SECONDS = 60

function storageMessage(error, fallback) {
  const message = String(error?.message || "")
  if (/not found|404/i.test(message)) return "This file could not be found."
  return fallback
}

function displayName(storedName) {
  const text = String(storedName || "")
  const stripped = text.replace(/^\d{10,}-/, "")
  return stripped || text || "Untitled file"
}

export function formatFileSize(bytes) {
  const size = Number(bytes)
  if (!Number.isFinite(size) || size < 0) return "Size unavailable"
  if (size < 1024 * 1024) {
    const kb = size / 1024
    return `${kb >= 10 ? kb.toFixed(0) : kb.toFixed(1)} KB`
  }
  return `${(size / (1024 * 1024)).toFixed(1)} MB`
}

function toFile(projectId, uploaderId, entry) {
  const metadata = entry.metadata || {}
  const path = uploaderId ? `${projectId}/${uploaderId}/${entry.name}` : `${projectId}/${entry.name}`
  return {
    path,
    name: displayName(entry.name),
    size: Number.isFinite(Number(metadata.size ?? metadata.contentLength))
      ? Number(metadata.size ?? metadata.contentLength)
      : null,
    mimeType: metadata.mimetype || "",
    uploadedAt: entry.created_at || entry.updated_at || "",
    uploaderId,
  }
}

function isFile(entry) {
  return Boolean(entry?.id) && entry.name && entry.name !== ".emptyFolderPlaceholder"
}

async function listFolder(prefix) {
  const rows = []
  const pageSize = 100
  let offset = 0
  for (;;) {
    const page = await supabase.storage.from(BUCKET).list(prefix, { limit: pageSize, offset })
    if (page.error) return { rows: [], error: page.error }
    const batch = page.data ?? []
    rows.push(...batch)
    if (batch.length < pageSize) return { rows, error: null }
    offset += pageSize
  }
}

export function projectFilePathProblem(path, projectId) {
  const text = String(path || "")
  if (!text || text.includes("..") || text.startsWith("/") || text.includes("\\")) {
    return "This file path is not allowed."
  }
  const parts = text.split("/")
  if (parts.length !== 3 || parts.some((part) => !part)) return "This file path is not allowed."
  if (String(projectId) !== parts[0]) return "This file does not belong to the selected project."
  return ""
}

export async function listProjectFiles(projectId) {
  if (!supabase) return { files: [], error: "Supabase is not connected.", truncated: false }
  const root = await listFolder(String(projectId))
  if (root.error) return { files: [], error: storageMessage(root.error, "Files could not be listed for this project."), truncated: false }
  const files = []
  for (const entry of root.rows) {
    if (!entry?.name || entry.name === ".emptyFolderPlaceholder") continue
    if (isFile(entry)) {
      files.push(toFile(projectId, "", entry))
      continue
    }
    const nested = await listFolder(`${projectId}/${entry.name}`)
    if (nested.error) return { files: [], error: storageMessage(nested.error, "Files could not be listed for this project."), truncated: false }
    for (const file of nested.rows) {
      if (isFile(file)) files.push(toFile(projectId, entry.name, file))
    }
  }
  files.sort((left, right) => String(right.uploadedAt).localeCompare(String(left.uploadedAt)))
  return { files, error: "", truncated: false }
}

export async function uploadProjectFile(projectId, userId, file) {
  const problem = validateProjectFile(file)
  if (problem) return { error: problem }
  if (!supabase) return { error: "Supabase is not connected." }
  if (!projectId || !userId) return { error: "The file was not uploaded because this account is not ready." }
  const safeName = String(file.name || "file").replace(/[^\w.\- ]+/g, "") || "file"
  const safeNameProblem = projectFileNameProblem(safeName)
  if (safeNameProblem) return { error: safeNameProblem }
  const path = `${projectId}/${userId}/${Date.now()}-${safeName}`
  const options = { upsert: false }
  if (file.type) options.contentType = file.type
  const { error } = await supabase.storage.from(BUCKET).upload(path, file, options)
  if (error) {
    if (/too many files were uploaded/i.test(error.message || "")) {
      return { error: "Too many files were uploaded. Try again later." }
    }
    return { error: "The file was not uploaded. This account can upload only for a project it can access." }
  }
  return { error: "" }
}

export async function removeProjectFile(path, projectId) {
  const problem = projectFilePathProblem(path, projectId)
  if (problem) return { error: problem }
  if (!supabase) return { error: "Supabase is not connected." }
  const { error } = await supabase.storage.from(BUCKET).remove([path])
  if (error) return { error: storageMessage(error, "The file could not be removed.") }
  return { error: "" }
}

export async function createProjectFileUrl(path) {
  if (!supabase) return { url: "", error: "Supabase is not connected." }
  if (!path) return { url: "", error: "This file could not be found." }
  const { data, error } = await supabase.storage.from(BUCKET).createSignedUrl(path, SIGNED_URL_SECONDS)
  if (error || !data?.signedUrl) return { url: "", error: storageMessage(error, "A temporary link could not be created.") }
  return { url: data.signedUrl, error: "" }
}

export async function downloadProjectFile(path, filename) {
  const signed = await createProjectFileUrl(path)
  if (signed.error) return signed.error
  try {
    const response = await fetch(signed.url)
    if (!response.ok) return "This file could not be downloaded."
    const blob = await response.blob()
    const objectUrl = URL.createObjectURL(blob)
    const link = document.createElement("a")
    link.href = objectUrl
    link.download = filename || "download"
    document.body.appendChild(link)
    link.click()
    link.remove()
    setTimeout(() => URL.revokeObjectURL(objectUrl), 1000)
    return ""
  } catch {
    return "This file could not be downloaded."
  }
}

export async function openProjectFile(path, pendingWindow) {
  const signed = await createProjectFileUrl(path)
  if (signed.error) {
    pendingWindow?.close()
    return signed.error
  }
  if (!pendingWindow) return "The browser blocked the new tab. Allow pop-ups for this site and try Open again."
  pendingWindow.location.href = signed.url
  pendingWindow.opener = null
  return ""
}

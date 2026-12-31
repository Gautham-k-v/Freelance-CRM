import {
  inspectBrowserReceiptSignedUrl,
  parseTrustedOrigin,
} from "../../supabase/functions/_shared/publicSignedUrl.js"

function pdfMagic(bytes) {
  return bytes.length >= 4
    && bytes[0] === 0x25
    && bytes[1] === 0x50
    && bytes[2] === 0x44
    && bytes[3] === 0x46
}

export function trustedBrowserSupabaseOrigin() {
  return parseTrustedOrigin(import.meta.env.VITE_SUPABASE_URL)
}

export function receiptSignedUrlProblem(url) {
  const trusted = trustedBrowserSupabaseOrigin()
  const inspected = inspectBrowserReceiptSignedUrl(url, trusted)
  return inspected.ok ? "" : "The receipt download link is not valid."
}

export async function downloadTrustedReceiptPdf(url, filename) {
  const problem = receiptSignedUrlProblem(url)
  if (problem) return { ok: false, message: problem }

  let response
  try {
    response = await fetch(url)
  } catch {
    return { ok: false, message: "The receipt file could not be retrieved. Check the connection and try again." }
  }

  if (response.status === 400 || response.status === 401 || response.status === 403) {
    return { ok: false, message: "The receipt download link expired. Use Download receipt to try again." }
  }
  if (!response.ok) {
    return { ok: false, message: "The receipt file could not be retrieved." }
  }

  const bytes = new Uint8Array(await response.arrayBuffer())
  if (!pdfMagic(bytes)) {
    return { ok: false, message: "The receipt file was not a valid PDF." }
  }

  const blob = new Blob([bytes], { type: "application/pdf" })
  const objectUrl = URL.createObjectURL(blob)
  try {
    const link = document.createElement("a")
    link.href = objectUrl
    link.download = filename || "receipt.pdf"
    link.rel = "noopener"
    document.body.appendChild(link)
    link.click()
    link.remove()
  } finally {
    window.setTimeout(() => URL.revokeObjectURL(objectUrl), 1000)
  }
  return { ok: true, message: "" }
}

export async function copyText(value) {
  const text = String(value ?? "")
  if (!text) return { ok: false, fallback: true }
  try {
    if (navigator.clipboard?.writeText) {
      await navigator.clipboard.writeText(text)
      return { ok: true, fallback: false }
    }
  } catch {
    return { ok: false, fallback: true }
  }
  return { ok: false, fallback: true }
}

import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1"
import { withBrowserCors } from "../_shared/cors.ts"

const MAX_BYTES = 10 * 1024 * 1024

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
    },
  })
}

function detectType(bytes: Uint8Array) {
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) return "image/jpeg"
  if (
    bytes.length >= 8
    && bytes[0] === 0x89 && bytes[1] === 0x50 && bytes[2] === 0x4e && bytes[3] === 0x47
    && bytes[4] === 0x0d && bytes[5] === 0x0a && bytes[6] === 0x1a && bytes[7] === 0x0a
  ) return "image/png"
  if (bytes.length >= 6 && bytes[0] === 0x47 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x38) {
    return "image/gif"
  }
  if (
    bytes.length >= 12
    && bytes[0] === 0x52 && bytes[1] === 0x49 && bytes[2] === 0x46 && bytes[3] === 0x46
    && bytes[8] === 0x57 && bytes[9] === 0x45 && bytes[10] === 0x42 && bytes[11] === 0x50
  ) return "image/webp"
  if (bytes.length >= 4 && bytes[0] === 0x25 && bytes[1] === 0x50 && bytes[2] === 0x44 && bytes[3] === 0x46) {
    return "application/pdf"
  }
  return ""
}

Deno.serve((request) => withBrowserCors(request, () => handleVerify(request)))

async function handleVerify(request: Request) {
  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? ""
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? ""
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? ""
    const authHeader = request.headers.get("Authorization") ?? ""
    if (!serviceKey) return json({ error: "Attachment verification is not configured." }, 500)

    const caller = createClient(supabaseUrl, anonKey, {
      auth: { persistSession: false, autoRefreshToken: false },
      global: { headers: { Authorization: authHeader } },
    })
    const token = authHeader.replace(/^Bearer\s+/i, "")
    const { data: userData, error: userError } = await caller.auth.getUser(token)
    if (userError || !userData.user) return json({ error: "Sign in before uploading an attachment." }, 401)

    const body = await request.json()
    const attachmentId = typeof body?.attachmentId === "string" ? body.attachmentId : ""
    if (!/^[0-9a-f-]{36}$/i.test(attachmentId)) return json({ error: "The attachment is not valid." }, 400)

    const { data: attachment, error: attachmentError } = await caller
      .from("message_attachments")
      .select("id, owner_id, object_name, detected_type, byte_size, deleted_at, verified_at")
      .eq("id", attachmentId)
      .maybeSingle()
    if (attachmentError || !attachment || attachment.owner_id !== userData.user.id || attachment.deleted_at) {
      return json({ error: "The attachment is not available." }, 403)
    }

    const admin = createClient(supabaseUrl, serviceKey, {
      auth: { persistSession: false, autoRefreshToken: false },
    })
    const downloaded = await admin.storage.from("message-attachments").download(attachment.object_name)
    if (downloaded.error || !downloaded.data) {
      await admin.rpc("reject_message_attachment", { p_attachment_id: attachmentId })
      return json({ error: "The uploaded file could not be verified." }, 400)
    }

    const buffer = new Uint8Array(await downloaded.data.arrayBuffer())
    const detected = detectType(buffer)
    if (
      buffer.byteLength < 1
      || buffer.byteLength > MAX_BYTES
      || buffer.byteLength !== attachment.byte_size
      || detected !== attachment.detected_type
    ) {
      await admin.storage.from("message-attachments").remove([attachment.object_name])
      await admin.rpc("reject_message_attachment", { p_attachment_id: attachmentId })
      return json({ error: "That file type is not allowed." }, 400)
    }

    const verified = await admin.rpc("mark_message_attachment_verified", { p_attachment_id: attachmentId })
    if (verified.error) return json({ error: "The attachment could not be verified." }, 400)
    return json({ ok: true, detectedType: detected })
  } catch {
    return json({ error: "The attachment could not be verified." }, 500)
  }
}

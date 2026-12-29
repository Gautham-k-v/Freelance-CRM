import { supabase } from "./supabase.js"

export async function fetchFailedEmails() {
  if (!supabase) return { status: "unavailable", rows: [] }
  const { data, error } = await supabase.rpc("admin_failed_emails")
  if (error) return { status: "unavailable", rows: [] }
  return { status: "ready", rows: data ?? [] }
}

export async function fetchDeliveryProblems(cursor) {
  if (!supabase) return { status: "unavailable", rows: [] }
  const { data, error } = await supabase.rpc("admin_notification_delivery_problems", {
    p_limit: 50,
    p_before: cursor?.createdAt ?? null,
    p_before_id: cursor?.notificationId ?? null,
  })
  if (error) return { status: "unavailable", rows: [] }
  return { status: "ready", rows: data ?? [] }
}

export async function fetchDeliveryOverview() {
  if (!supabase) return { status: "unavailable", overview: null }
  const { data, error } = await supabase.rpc("admin_email_delivery_overview")
  if (error) return { status: "unavailable", overview: null }
  const overview = Array.isArray(data) ? data[0] : data
  return { status: "ready", overview: overview ?? null }
}

export async function fetchEmailDeliveries(status) {
  if (!supabase) return { status: "unavailable", rows: [] }
  const { data, error } = await supabase.rpc("admin_email_deliveries", {
    p_status: status || null,
    p_limit: 50,
  })
  if (error) return { status: "unavailable", rows: [] }
  return { status: "ready", rows: data ?? [] }
}

export async function requeueFailedEmail(emailId) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  const { data, error } = await supabase.rpc("requeue_failed_email", { p_id: emailId })
  if (error || data !== true) return { ok: false, message: "That failed email could not be queued again." }
  return { ok: true, message: "The failed email was queued again." }
}

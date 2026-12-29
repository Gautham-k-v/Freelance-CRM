import { supabase } from "./supabase.js"

export const PREFERENCE_DEFAULTS = {
  in_app_activity: true,
  in_app_messages: true,
  in_app_meetings: true,
  in_app_finance: true,
  in_app_reminders: true,
  email_activity: true,
  email_messages: true,
  email_meetings: true,
  email_finance: true,
  email_reminders: true,
}

const PREFERENCE_COLUMNS =
  "in_app_activity, in_app_messages, in_app_meetings, in_app_finance, in_app_reminders, email_activity, email_messages, email_meetings, email_finance, email_reminders"

export async function fetchNotificationPreferences(userId) {
  if (!supabase) return { status: "error", prefs: PREFERENCE_DEFAULTS, message: "Supabase is not connected." }
  if (!userId) return { status: "error", prefs: PREFERENCE_DEFAULTS, message: "Sign in to manage notification preferences." }
  const { data, error } = await supabase
    .from("notification_preferences")
    .select(PREFERENCE_COLUMNS)
    .eq("user_id", userId)
    .maybeSingle()
  if (error) return { status: "error", prefs: PREFERENCE_DEFAULTS, message: "Notification preferences could not be loaded." }
  return { status: "ready", prefs: { ...PREFERENCE_DEFAULTS, ...(data || {}) }, message: "" }
}

export async function saveNotificationPreferences(userId, prefs) {
  if (!supabase) return { ok: false, message: "Supabase is not connected." }
  if (!userId) return { ok: false, message: "Sign in to manage notification preferences." }
  const payload = { user_id: userId, updated_at: new Date().toISOString() }
  for (const key of Object.keys(PREFERENCE_DEFAULTS)) {
    payload[key] = Boolean(prefs?.[key])
  }
  const { error } = await supabase.from("notification_preferences").upsert(payload, { onConflict: "user_id" })
  if (error) return { ok: false, message: "Notification preferences could not be saved." }
  return { ok: true, message: "Notification preferences saved." }
}

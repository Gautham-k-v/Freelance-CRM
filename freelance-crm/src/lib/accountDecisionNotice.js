import { supabase } from "./supabase.js"

const DECISION_EVENTS = ["account.approved", "account.rejected"]

export async function fetchOwnDecisionNotice(userId) {
  if (!supabase) {
    return { status: "empty", notice: null, message: "" }
  }
  if (!userId) {
    return { status: "error", notice: null, message: "The account decision notice could not be loaded." }
  }

  const { data, error } = await supabase
    .from("notifications")
    .select("id, event_type, title, body, created_at")
    .eq("recipient_user_id", userId)
    .in("event_type", DECISION_EVENTS)
    .order("created_at", { ascending: false })
    .order("id", { ascending: false })
    .limit(1)
    .maybeSingle()

  if (error) {
    return { status: "error", notice: null, message: "The account decision notice could not be loaded." }
  }
  if (!data) return { status: "empty", notice: null, message: "" }
  return {
    status: "ready",
    notice: {
      id: data.id,
      event_type: data.event_type,
      title: data.title || (data.event_type === "account.rejected" ? "Account not approved" : "Account approved"),
      body: data.body || "",
      created_at: data.created_at,
    },
    message: "",
  }
}

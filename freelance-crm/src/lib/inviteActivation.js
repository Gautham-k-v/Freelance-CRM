import { supabase } from "./supabase.js"

export async function activateInvitedAccount() {
  if (!supabase) return "Supabase is not connected."
  const { error } = await supabase.rpc("activate_invited_account")
  if (!error) return ""
  const text = String(error.message || "")
  if (/password/i.test(text)) return "Set a password before opening the workspace."
  if (/invitation link/i.test(text)) return "Open the invitation link from your email on this device."
  if (/no longer waiting/i.test(text)) return "This invitation is no longer waiting for setup."
  return "The workspace could not be opened yet. Save the password again."
}

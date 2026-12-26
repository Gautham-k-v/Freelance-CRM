import { createClient } from "@supabase/supabase-js"

const supabaseUrl = import.meta.env.VITE_SUPABASE_URL?.trim()
const supabaseAnonKey = import.meta.env.VITE_SUPABASE_ANON_KEY?.trim()

function missingVariableNames() {
  const missing = []
  if (!supabaseUrl) missing.push("VITE_SUPABASE_URL")
  if (!supabaseAnonKey) missing.push("VITE_SUPABASE_ANON_KEY")
  return missing
}

function invalidUrlMessage() {
  if (!supabaseUrl) return null
  try {
    const url = new URL(supabaseUrl)
    if (url.protocol !== "https:" && url.protocol !== "http:") {
      return "VITE_SUPABASE_URL is not a valid http(s) URL."
    }
    const path = url.pathname.replace(/\/$/, "") || "/"
    if (path !== "/") {
      return "VITE_SUPABASE_URL should be the Project URL only, ending at .supabase.co. Remove anything after it, such as /rest/v1, then restart the dev server."
    }
    return null
  } catch {
    return "VITE_SUPABASE_URL is not a valid http(s) URL."
  }
}

/**
 * Returns a setup error, or null when both variables look usable.
 * This does not contact Supabase. It only checks the local configuration.
 */
export function getSupabaseConfigError() {
  const missing = missingVariableNames()
  if (missing.length > 0) {
    return `Supabase is not configured. Add ${missing.join(" and ")} to freelance-crm/.env, then restart the dev server.`
  }
  return invalidUrlMessage()
}

const authStorage = {
  getItem(key) {
    return chosenStore().getItem(key)
  },
  setItem(key, value) {
    const keep = chosenStore()
    const other = keep === localStorage ? sessionStorage : localStorage
    other.removeItem(key)
    keep.setItem(key, value)
  },
  removeItem(key) {
    localStorage.removeItem(key)
    sessionStorage.removeItem(key)
  },
}

function chosenStore() {
  return localStorage.getItem("crm-auth-remember") === "0" ? sessionStorage : localStorage
}

function shouldDetectPkceCallback(_url, params) {
  return Boolean(params?.code)
}

function createSupabaseClient() {
  const configError = getSupabaseConfigError()
  if (configError) return null

  try {
    return createClient(supabaseUrl, supabaseAnonKey, {
      auth: {
        storage: authStorage,
        persistSession: true,
        autoRefreshToken: true,
        flowType: "pkce",
        detectSessionInUrl: shouldDetectPkceCallback,
      },
    })
  } catch {
    console.error("[Supabase] The client could not be created.")
    return null
  }
}

export const supabase = createSupabaseClient()

/**
 * Checks the local configuration, then asks the Supabase client to read a table
 * that this project does not have yet. A "table not found" response still proves
 * the project accepted the key. This does not create tables or change data.
 */
export async function checkSupabaseConnection() {
  const configError = getSupabaseConfigError()
  if (configError || !supabase) {
    return { ok: false, message: configError || "Supabase client was not created." }
  }

  try {
    const { error } = await supabase.from("crm_connection_check").select("id").limit(1)

    if (!error || error.code === "PGRST205" || error.code === "42P01") {
      return {
        ok: true,
        message: "Supabase client is configured, and the project accepted the publishable key.",
      }
    }

    const rejected = error.status === 401 || error.code === "PGRST301" || /invalid api key/i.test(error.message ?? "")
    if (rejected) {
      return {
        ok: false,
        message: "The Supabase project was reached, but it rejected the publishable key.",
      }
    }

    return {
      ok: false,
      message: "The Supabase project responded, but the connection check did not succeed. Check the Project URL and publishable key, then restart the dev server.",
    }
  } catch {
    return {
      ok: false,
      message: "Could not reach the Supabase project. Check the URL and your network, then restart the dev server.",
    }
  }
}

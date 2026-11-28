import { createContext, useContext, useEffect, useMemo, useState } from "react"
import { getSupabaseConfigError, supabase } from "../lib/supabase.js"

const AuthContext = createContext(null)

function profileProblem(error) {
  if (!error) return ""
  if (error.code === "PGRST205" || error.code === "42P01") {
    return "The profiles table is not set up yet. Run supabase/auth_access.sql in the Supabase SQL Editor, then sign in again."
  }
  if (error.code === "42501") {
    return "This account can sign in, but it is not allowed to read profiles yet. Run supabase/auth_access.sql in the Supabase SQL Editor."
  }
  return "Your profile could not be loaded. Run the authentication SQL, then try again."
}

export function AuthProvider({ children }) {
  const [session, setSession] = useState(null)
  const [profile, setProfile] = useState(null)
  const [profileIssue, setProfileIssue] = useState(() =>
    supabase ? "" : getSupabaseConfigError() || "Supabase client was not created.",
  )
  const [ready, setReady] = useState(() => !supabase)

  useEffect(() => {
    if (!supabase) return undefined

    let active = true

    async function loadProfile(userId) {
      let result = await supabase
        .from("profiles")
        .select("id, full_name, email, role, avatar_url, status")
        .eq("id", userId)
        .maybeSingle()
      if (result.error && /status|column|schema cache/i.test(result.error.message || "")) {
        result = await supabase.from("profiles").select("id, full_name, email, role, avatar_url").eq("id", userId).maybeSingle()
      }
      const { data, error } = result
      if (!active) return
      if (error) {
        setProfile(null)
        setProfileIssue(profileProblem(error))
        return
      }
      setProfileIssue("")
      setProfile(data)
    }

    supabase.auth.getSession().then(({ data }) => {
      if (!active) return
      setSession(data.session)
      if (!data.session) {
        setReady(true)
        return
      }
      loadProfile(data.session.user.id).finally(() => {
        if (active) setReady(true)
      })
    })

    const { data: subscription } = supabase.auth.onAuthStateChange((_event, nextSession) => {
      setSession(nextSession)
      if (!nextSession) {
        setProfile(null)
        setProfileIssue("")
        setReady(true)
        return
      }
      setTimeout(() => {
        loadProfile(nextSession.user.id).finally(() => {
          if (active) setReady(true)
        })
      }, 0)
    })

    return () => {
      active = false
      subscription.subscription.unsubscribe()
    }
  }, [])

  const value = useMemo(() => {
    async function signIn({ email, password, remember }) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      localStorage.setItem("crm-auth-remember", remember ? "1" : "0")
      const { error } = await supabase.auth.signInWithPassword({
        email: email.trim(),
        password,
      })
      if (!error) return ""
      if (/invalid login credentials/i.test(error.message)) return "Email or password is incorrect."
      if (/email not confirmed/i.test(error.message)) return "Confirm your email before signing in."
      return "Sign-in failed. Check the email and password, then try again."
    }

    async function signOut() {
      if (!supabase) return
      await supabase.auth.signOut()
    }

    async function requestPasswordReset(email) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      const redirectTo = `${window.location.origin}${import.meta.env.BASE_URL}reset-password`
      const { error } = await supabase.auth.resetPasswordForEmail(email.trim(), { redirectTo })
      if (!error) return ""
      return "The reset email could not be sent. Try again in a moment."
    }

    async function updatePassword(password) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      const { error } = await supabase.auth.updateUser({ password })
      if (!error) return ""
      return "The new password was not saved. Open the reset link again and choose a password of at least 8 characters."
    }

    async function updateAccountName(fullName) {
      if (!supabase || !profile) return "Your account is not available."
      const { error } = await supabase.from("profiles").update({ full_name: fullName }).eq("id", profile.id)
      if (error) return "The account name could not be saved."
      setProfile((current) => (current ? { ...current, full_name: fullName } : current))
      return ""
    }

    return {
      ready,
      session,
      profile,
      profileIssue,
      signIn,
      signOut,
      requestPasswordReset,
      updatePassword,
      updateAccountName,
    }
  }, [profile, profileIssue, ready, session])

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}

// eslint-disable-next-line react-refresh/only-export-components -- hook is the public API for this provider
export function useAuth() {
  const context = useContext(AuthContext)
  if (!context) throw new Error("useAuth must be used within AuthProvider")
  return context
}

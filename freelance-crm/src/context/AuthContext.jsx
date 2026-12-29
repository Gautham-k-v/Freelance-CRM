import { createContext, useContext, useEffect, useMemo, useState } from "react"
import { isLoginRole, roleLabel } from "../lib/roles.js"
import { clearAuthCallbackParams, readAuthCallbackError } from "../lib/authCallback.js"
import { getSupabaseConfigError, supabase } from "../lib/supabase.js"
import {
  clearGoogleAttempt,
  clearGooglePromptShown,
  completeGoogleRegistration,
  provisionGoogleRegistration,
  googleRedirectTo,
  consumeGoogleReturnError,
  rememberGoogleAttempt,
  rememberGoogleReturnError,
  storedGoogleAttempt,
} from "../lib/googleAuth.js"
import { isPublicSignupRole } from "../lib/registerApi.js"

const AuthContext = createContext(null)
let googleFinishInFlight = null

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
  const [signingIn, setSigningIn] = useState(false)
  const [googleReturnError, setGoogleReturnError] = useState(() => consumeGoogleReturnError())

  useEffect(() => {
    if (!supabase) return undefined

    let active = true

    async function loadProfile(userId) {
      let result = await supabase
        .from("profiles")
        .select("id, full_name, email, role, avatar_url, status, account_origin, timezone")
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

    supabase.auth.getSession().then(async ({ data, error: sessionError }) => {
      if (!active) return
      const callbackError = readAuthCallbackError()
      if (callbackError || sessionError) {
        const message = callbackError || "Google sign-in could not be completed. Try again."
        clearAuthCallbackParams()
        if (sessionStorage.getItem("crm-google-role")) {
          rememberGoogleReturnError(message)
          setGoogleReturnError(message)
          clearGoogleAttempt()
        }
      }
      setSession(data.session)
      if (!data.session) {
        setReady(true)
        return
      }
      const pendingGoogle = sessionStorage.getItem("crm-google-role")
      async function abandonGoogleSession(message) {
        await supabase.auth.signOut()
        clearGoogleAttempt()
        rememberGoogleReturnError(message)
        if (!active) return
        setGoogleReturnError(message)
        setSession(null)
        setProfile(null)
        setProfileIssue("")
        setReady(true)
        setSigningIn(false)
      }
      if (pendingGoogle) {
        setSigningIn(true)
        try {
          if (!googleFinishInFlight) {
            googleFinishInFlight = (async () => {
              const storedRole = pendingGoogle
              const storedIntent = sessionStorage.getItem("crm-google-intent") || ""
              const storedIntentSecret = sessionStorage.getItem("crm-google-intent-secret") || ""
              const storedMode = sessionStorage.getItem("crm-google-mode") === "register" ? "register" : "login"
              if (storedMode === "register") {
                const completed = await completeGoogleRegistration({
                  intentId: storedIntent,
                  intentSecret: storedIntentSecret,
                  role: storedRole,
                })
                if (completed.error) return completed.error
              }
              const { data: nextProfile } = await supabase
                .from("profiles")
                .select("role, status, account_origin")
                .eq("id", data.session.user.id)
                .maybeSingle()
              if (!nextProfile?.role) {
                return "This Google account is not assigned to a CRM role yet. Use the developer or employer registration page."
              }
              if (nextProfile.role !== storedRole) {
                return `This account cannot use the ${roleLabel(storedRole)} sign-in page. Choose the sign-in page for this account.`
              }
              clearGoogleAttempt()
              clearAuthCallbackParams()
              return ""
            })().finally(() => {
              googleFinishInFlight = null
            })
          }
          const finishError = await googleFinishInFlight
          if (finishError) {
            await abandonGoogleSession(finishError)
            return
          }
        } finally {
          if (active) setSigningIn(false)
        }
      }
      const { data: latest } = await supabase.auth.getSession()
      if (!active) return
      if (!latest.session) {
        setSession(null)
        setProfile(null)
        setReady(true)
        return
      }
      setSession(latest.session)
      loadProfile(latest.session.user.id).finally(() => {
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

    function reloadVisibleProfile() {
      if (!active || document.visibilityState === "hidden") return
      supabase.auth.getSession().then(({ data }) => {
        if (!active || !data.session) return
        loadProfile(data.session.user.id)
      })
    }

    window.addEventListener("focus", reloadVisibleProfile)
    document.addEventListener("visibilitychange", reloadVisibleProfile)

    return () => {
      active = false
      window.removeEventListener("focus", reloadVisibleProfile)
      document.removeEventListener("visibilitychange", reloadVisibleProfile)
      subscription.subscription.unsubscribe()
    }
  }, [])

  const value = useMemo(() => {
    async function signIn({ email, password, remember, expectedRole }) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      if (!isLoginRole(expectedRole)) return "Choose a sign-in page for your account role."
      setSigningIn(true)
      try {
        localStorage.setItem("crm-auth-remember", remember ? "1" : "0")
        const { data, error } = await supabase.auth.signInWithPassword({
          email: email.trim(),
          password,
        })
        if (error) {
          if (/invalid login credentials/i.test(error.message)) return "Email or password is incorrect."
          if (/email not confirmed/i.test(error.message)) return "Confirm your email before signing in."
          return "Sign-in failed. Check the email and password, then try again."
        }
        const userId = data.user?.id
        if (!userId) {
          await supabase.auth.signOut()
          return "Sign-in failed. Check the email and password, then try again."
        }
        const { data: nextProfile, error: profileError } = await supabase
          .from("profiles")
          .select("role, status")
          .eq("id", userId)
          .maybeSingle()
        if (profileError || nextProfile?.role !== expectedRole) {
          await supabase.auth.signOut()
          return `This account cannot use the ${roleLabel(expectedRole)} sign-in page. Choose the sign-in page for this account.`
        }
        return ""
      } finally {
        setSigningIn(false)
      }
    }

    async function finishGoogleSession(expectedRole) {
      if (googleFinishInFlight) return googleFinishInFlight
      googleFinishInFlight = (async () => {
        const stored = storedGoogleAttempt()
        const role = expectedRole || stored.role
        const { data: sessionData } = await supabase.auth.getSession()
        const userId = sessionData.session?.user?.id
        if (!userId) return "Google sign-in did not create a session."

        if (stored.mode === "register") {
          if (!isPublicSignupRole(stored.role) || !stored.intentId || !stored.intentSecret) {
            await supabase.auth.signOut()
            clearGoogleAttempt()
            return "Public Google registration is available only for developer and employer accounts."
          }
          const completed = await completeGoogleRegistration({
            intentId: stored.intentId,
            intentSecret: stored.intentSecret,
            role: stored.role,
          })
          if (completed.error) {
            await supabase.auth.signOut()
            clearGoogleAttempt()
            return completed.error
          }
        }

        const { data: nextProfile, error: profileError } = await supabase
          .from("profiles")
          .select("role, status, account_origin")
          .eq("id", userId)
          .maybeSingle()
        if (profileError || !nextProfile?.role) {
          await supabase.auth.signOut()
          clearGoogleAttempt()
          return "This Google account is not assigned to a CRM role yet. Use the developer or employer registration page."
        }
        if (role && nextProfile.role !== role) {
          await supabase.auth.signOut()
          clearGoogleAttempt()
          return `This account cannot use the ${roleLabel(role)} sign-in page. Choose the sign-in page for this account.`
        }
        clearGoogleAttempt()
        clearAuthCallbackParams()
        await refreshProfile()
        return ""
      })().finally(() => {
        googleFinishInFlight = null
      })
      return googleFinishInFlight
    }

    async function signInWithGoogle({ expectedRole, remember = true, mode = "login", intentId = "", intentSecret = "" }) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      if (mode === "register") {
        if (!isPublicSignupRole(expectedRole) || !intentId || !intentSecret) {
          return "Public Google registration is available only for developer and employer accounts."
        }
      } else if (!isLoginRole(expectedRole)) {
        return "Choose a sign-in page for your account role."
      }
      setSigningIn(true)
      setGoogleReturnError("")
      try {
        localStorage.setItem("crm-auth-remember", remember ? "1" : "0")
        rememberGoogleAttempt({ role: expectedRole, intentId, intentSecret, mode })
        const { error } = await supabase.auth.signInWithOAuth({
          provider: "google",
          options: {
            redirectTo: googleRedirectTo(expectedRole, mode),
            queryParams: { prompt: "select_account" },
          },
        })
        if (error) {
          clearGoogleAttempt()
          return "Google sign-in could not be started. Try again or use email and password."
        }
        return ""
      } finally {
        setSigningIn(false)
      }
    }

    async function registerWithGoogleCredential({ expectedRole, remember = true, intentId = "", intentSecret = "", credential = "", authCode = "", nonce = "" }) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      if (!isPublicSignupRole(expectedRole) || !intentId || !intentSecret) {
        return "Public Google registration is available only for developer and employer accounts."
      }
      if (!credential && !authCode) return "Google sign-in was cancelled."
      setSigningIn(true)
      setGoogleReturnError("")
      try {
        localStorage.setItem("crm-auth-remember", remember ? "1" : "0")
        rememberGoogleAttempt({ role: expectedRole, intentId, intentSecret, mode: "register" })
        const provisioned = await provisionGoogleRegistration({
          intentId,
          intentSecret,
          role: expectedRole,
          idToken: credential,
          authCode,
          nonce,
        })
        if (provisioned.error || !provisioned.idToken) {
          clearGoogleAttempt()
          return provisioned.error || "Google registration could not be completed."
        }
        const { error } = await supabase.auth.signInWithIdToken({
          provider: "google",
          token: provisioned.idToken,
          nonce: nonce || undefined,
        })
        if (error) {
          clearGoogleAttempt()
          if (/nonce/i.test(error.message || "")) return "Google sign-in could not be verified. Try again."
          return "Google sign-in failed. Try again or use email and password."
        }
        return finishGoogleSession(expectedRole)
      } finally {
        setSigningIn(false)
      }
    }

    async function signInWithGoogleIdToken({ credential, nonce, expectedRole, remember = true, mode = "login", intentId = "", intentSecret = "" }) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      if (!credential) return "Google sign-in was cancelled."
      if (mode === "register") {
        if (!isPublicSignupRole(expectedRole) || !intentId || !intentSecret) {
          return "Public Google registration is available only for developer and employer accounts."
        }
      } else if (!isLoginRole(expectedRole)) {
        return "Choose a sign-in page for your account role."
      }
      setSigningIn(true)
      setGoogleReturnError("")
      try {
        localStorage.setItem("crm-auth-remember", remember ? "1" : "0")
        rememberGoogleAttempt({ role: expectedRole, intentId, intentSecret, mode })
        const { error } = await supabase.auth.signInWithIdToken({
          provider: "google",
          token: credential,
          nonce,
        })
        if (error) {
          clearGoogleAttempt()
          if (/nonce/i.test(error.message || "")) return "Google sign-in could not be verified. Try again."
          return "Google sign-in failed. Try again or use email and password."
        }
        return finishGoogleSession(expectedRole)
      } finally {
        setSigningIn(false)
      }
    }

    async function signOut() {
      if (!supabase) return
      clearGooglePromptShown()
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

    async function changePassword({ currentPassword, newPassword }) {
      if (!supabase) return getSupabaseConfigError() || "Supabase client was not created."
      if (!session?.user?.email) return "Sign in before changing your password."
      if (!profile || profile.status !== "active") return "This account cannot change its password until it is active."
      if (!currentPassword) return "Current password is required."
      if (!newPassword || newPassword.length < 8) return "Password must be at least 8 characters."
      if (currentPassword === newPassword) return "Choose a new password that is different from the current password."

      const verified = await supabase.auth.signInWithPassword({
        email: session.user.email,
        password: currentPassword,
      })
      if (verified.error) return "Current password is incorrect."

      const { error } = await supabase.auth.updateUser({ password: newPassword })
      if (error) {
        if (/at least|weak|password/i.test(error.message || "")) {
          return "The new password was not saved. Choose a password of at least 8 characters."
        }
        return "The new password was not saved. Try again."
      }

      await supabase.auth.signOut({ scope: "others" })
      return ""
    }

    async function refreshProfile() {
      if (!supabase) return null
      const { data: sessionData } = await supabase.auth.getSession()
      const userId = sessionData.session?.user?.id
      if (!userId) return null
      let result = await supabase
        .from("profiles")
        .select("id, full_name, email, role, avatar_url, status, account_origin, timezone")
        .eq("id", userId)
        .maybeSingle()
      if (result.error && /status|column|schema cache/i.test(result.error.message || "")) {
        result = await supabase.from("profiles").select("id, full_name, email, role, avatar_url").eq("id", userId).maybeSingle()
      }
      if (result.error) {
        setProfile(null)
        setProfileIssue(profileProblem(result.error))
        return null
      }
      setProfileIssue("")
      setProfile(result.data)
      return result.data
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
      signingIn,
      googleReturnError,
      signIn,
      signInWithGoogle,
      signInWithGoogleIdToken,
      registerWithGoogleCredential,
      finishGoogleSession,
      signOut,
      requestPasswordReset,
      updatePassword,
      changePassword,
      refreshProfile,
      updateAccountName,
    }
  }, [googleReturnError, profile, profileIssue, ready, session, signingIn])

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}

// eslint-disable-next-line react-refresh/only-export-components -- hook is the public API for this provider
export function useAuth() {
  const context = useContext(AuthContext)
  if (!context) throw new Error("useAuth must be used within AuthProvider")
  return context
}

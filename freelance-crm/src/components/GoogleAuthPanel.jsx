import { useEffect, useRef, useState } from "react"
import { useAuth } from "../context/AuthContext.jsx"
import {
  createGoogleNonce,
  googleAuthConfigured,
  googleClientId,
  googlePromptAlreadyShown,
  loadGoogleIdentityScript,
  markGooglePromptShown,
  requestGoogleAuthCode,
  startGoogleRegistration,
} from "../lib/googleAuth.js"
import { isPublicSignupRole } from "../lib/registerApi.js"

export default function GoogleAuthPanel({ role, mode = "login", remember = true }) {
  const { signInWithGoogle, signInWithGoogleIdToken, registerWithGoogleCredential, session, googleReturnError } = useAuth()
  const [error, setError] = useState("")
  const [notice, setNotice] = useState("")
  const [busy, setBusy] = useState(false)
  const nonceRef = useRef("")
  const visibleError = error || googleReturnError || ""

  useEffect(() => {
    if (!googleAuthConfigured() || session) return undefined
    let cancelled = false

    async function promptOneTap() {
      try {
        const google = await loadGoogleIdentityScript()
        if (cancelled || !google?.accounts?.id) return
        const nonce = await createGoogleNonce()
        nonceRef.current = nonce.raw
        google.accounts.id.initialize({
          client_id: googleClientId(),
          nonce: nonce.hashed,
          auto_select: false,
          cancel_on_tap_outside: true,
          use_fedcm_for_prompt: true,
          callback: async (response) => {
            if (!response?.credential) {
              setNotice("Google sign-in was cancelled.")
              return
            }
            setBusy(true)
            setError("")
            let intentId = ""
            let intentSecret = ""
            if (mode === "register") {
              if (!isPublicSignupRole(role)) {
                setBusy(false)
                setError("Public Google registration is available only for developer and employer accounts.")
                return
              }
              const startedIntent = await startGoogleRegistration(role)
              if (startedIntent.error || !startedIntent.intentId || !startedIntent.intentSecret) {
                setBusy(false)
                setError(startedIntent.error || "Google registration could not be started.")
                return
              }
              intentId = startedIntent.intentId
              intentSecret = startedIntent.intentSecret
            }
            const message = mode === "register"
              ? await registerWithGoogleCredential({
                expectedRole: role,
                remember,
                intentId,
                intentSecret,
                credential: response.credential,
                nonce: nonceRef.current,
              })
              : await signInWithGoogleIdToken({
                credential: response.credential,
                nonce: nonceRef.current,
                expectedRole: role,
                remember,
                mode,
                intentId,
                intentSecret,
              })
            setBusy(false)
            if (message) setError(message)
          },
        })
        if (!googlePromptAlreadyShown()) {
          markGooglePromptShown()
          google.accounts.id.prompt((notification) => {
            if (notification.isNotDisplayed() || notification.isSkippedMoment() || notification.isDismissedMoment()) {
              setNotice("Google One-Tap is unavailable. Continue with Google or email and password.")
            }
          })
        }
      } catch {
        if (!cancelled) setNotice("Google One-Tap is unavailable in this browser. Continue with Google or email and password.")
      }
    }

    const timer = window.setTimeout(() => {
      promptOneTap()
    }, 0)
    return () => {
      cancelled = true
      window.clearTimeout(timer)
      window.google?.accounts?.id?.cancel()
    }
  }, [mode, remember, registerWithGoogleCredential, role, session, signInWithGoogleIdToken])

  async function onGoogleClick() {
    if (busy) return
    setBusy(true)
    setError("")
    setNotice("")
    let intentId = ""
    let intentSecret = ""
    if (mode === "register") {
      if (!isPublicSignupRole(role)) {
        setBusy(false)
        setError("Public Google registration is available only for developer and employer accounts.")
        return
      }
      const startedIntent = await startGoogleRegistration(role)
      if (startedIntent.error || !startedIntent.intentId || !startedIntent.intentSecret) {
        setBusy(false)
        setError(startedIntent.error || "Google registration could not be started.")
        return
      }
      intentId = startedIntent.intentId
      intentSecret = startedIntent.intentSecret
    }
    if (mode === "register") {
      try {
        const authCode = await requestGoogleAuthCode()
        const message = await registerWithGoogleCredential({
          expectedRole: role,
          remember,
          intentId,
          intentSecret,
          authCode,
        })
        setBusy(false)
        if (message) setError(message)
      } catch (caught) {
        setBusy(false)
        setError(caught?.message || "Google sign-in could not be started.")
      }
      return
    }
    const message = await signInWithGoogle({ expectedRole: role, remember, mode, intentId, intentSecret })
    setBusy(false)
    if (message) setError(message)
  }

  return (
    <div className="google-auth">
      <div className="auth-divider" role="separator">
        <span>or</span>
      </div>
      <button type="button" className="btn google-btn" onClick={onGoogleClick} disabled={busy}>
        {busy ? "Connecting to Google…" : "Continue with Google"}
      </button>
      {notice ? (
        <p className="save-note" role="status">
          {notice}
        </p>
      ) : null}
      {visibleError ? (
        <p className="form-banner" role="alert">
          {visibleError}
        </p>
      ) : null}
    </div>
  )
}

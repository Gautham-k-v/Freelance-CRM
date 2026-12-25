import { useState } from "react"
import PrimaryButton from "./PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"

export default function ChangePasswordForm() {
  const { changePassword } = useAuth()
  const [currentPassword, setCurrentPassword] = useState("")
  const [password, setPassword] = useState("")
  const [confirm, setConfirm] = useState("")
  const [showPassword, setShowPassword] = useState(false)
  const [error, setError] = useState("")
  const [message, setMessage] = useState("")
  const [submitting, setSubmitting] = useState(false)

  async function onSubmit(event) {
    event.preventDefault()
    if (submitting) return
    setMessage("")
    if (!currentPassword) {
      setError("Current password is required.")
      return
    }
    if (!password) {
      setError("New password is required.")
      return
    }
    if (password.length < 8) {
      setError("Password must be at least 8 characters.")
      return
    }
    if (password !== confirm) {
      setError("The passwords do not match.")
      return
    }
    setError("")
    setSubmitting(true)
    const result = await changePassword({ currentPassword, newPassword: password })
    setSubmitting(false)
    if (result) {
      setError(result)
      return
    }
    setCurrentPassword("")
    setPassword("")
    setConfirm("")
    setMessage("Password updated. Other signed-in sessions were closed.")
  }

  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className={`field ${error ? "has-error" : ""}`}>
        <label htmlFor="current-password">Current password</label>
        <div className="password-field">
          <input
            id="current-password"
            type={showPassword ? "text" : "password"}
            autoComplete="current-password"
            value={currentPassword}
            onChange={(event) => setCurrentPassword(event.target.value)}
          />
          <button
            type="button"
            className="btn btn-ghost password-toggle"
            onClick={() => setShowPassword((value) => !value)}
          >
            {showPassword ? "Hide" : "Show"}
          </button>
        </div>
      </div>
      <div className="field">
        <label htmlFor="account-new-password">New password</label>
        <input
          id="account-new-password"
          type={showPassword ? "text" : "password"}
          autoComplete="new-password"
          value={password}
          onChange={(event) => setPassword(event.target.value)}
        />
      </div>
      <div className="field">
        <label htmlFor="account-confirm-password">Confirm new password</label>
        <input
          id="account-confirm-password"
          type={showPassword ? "text" : "password"}
          autoComplete="new-password"
          value={confirm}
          onChange={(event) => setConfirm(event.target.value)}
        />
        {error ? <p className="field-error">{error}</p> : null}
        {message ? <p className="save-note">{message}</p> : null}
      </div>
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={submitting}>
          {submitting ? "Saving…" : "Change password"}
        </PrimaryButton>
      </div>
    </form>
  )
}

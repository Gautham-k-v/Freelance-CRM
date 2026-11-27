import { useState } from "react"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import { useCrm } from "../context/CrmContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function SettingsPage() {
  const { profile, updateProfile } = useCrm()
  const [draft, setDraft] = useState(profile)
  const [errors, setErrors] = useState({})
  const [saved, setSaved] = useState(false)
  usePageTitle("Settings")

  function update(field, value) {
    setDraft((prev) => ({ ...prev, [field]: value }))
    setSaved(false)
    setErrors((prev) => ({ ...prev, [field]: undefined }))
  }

  function onSubmit(event) {
    event.preventDefault()
    const nextErrors = {}
    if (!draft.name.trim()) nextErrors.name = "Name is required."
    if (!draft.email.trim()) nextErrors.email = "Email is required."
    else if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(draft.email.trim())) nextErrors.email = "Enter a valid email address."
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length) return
    updateProfile(draft)
    setSaved(true)
  }

  return (
    <div className="stack settings-layout">
      <PageHeader title="Settings" subtitle="This profile is stored in the app only. Nothing is sent to a server." />
      <form className="card card-pad lead-form" onSubmit={onSubmit} noValidate>
        <div className="form-grid single">
          <div className={`field ${errors.name ? "has-error" : ""}`}>
            <label htmlFor="settings-name">
              Name <span className="req">*</span>
            </label>
            <input
              id="settings-name"
              value={draft.name}
              autoComplete="name"
              aria-invalid={Boolean(errors.name)}
              onChange={(event) => update("name", event.target.value)}
            />
            {errors.name ? <p className="field-error">{errors.name}</p> : null}
          </div>
          <div className={`field ${errors.email ? "has-error" : ""}`}>
            <label htmlFor="settings-email">
              Email <span className="req">*</span>
            </label>
            <input
              id="settings-email"
              type="email"
              value={draft.email}
              autoComplete="email"
              aria-invalid={Boolean(errors.email)}
              onChange={(event) => update("email", event.target.value)}
            />
            {errors.email ? <p className="field-error">{errors.email}</p> : null}
          </div>
          <div className="field">
            <label htmlFor="settings-business">Business name</label>
            <input
              id="settings-business"
              value={draft.business}
              autoComplete="organization"
              onChange={(event) => update("business", event.target.value)}
            />
          </div>
        </div>
        <div className="form-actions">
          <PrimaryButton type="submit">Save profile</PrimaryButton>
          {saved ? (
            <p className="save-note" role="status">
              Profile saved. The sidebar and header now use this name.
            </p>
          ) : null}
        </div>
      </form>
    </div>
  )
}

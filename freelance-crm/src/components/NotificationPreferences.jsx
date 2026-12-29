import { useEffect, useState } from "react"
import LoadingState from "./LoadingState.jsx"
import PrimaryButton from "./PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { useToast } from "../context/ToastContext.jsx"
import {
  PREFERENCE_DEFAULTS,
  fetchNotificationPreferences,
  saveNotificationPreferences,
} from "../lib/notificationPreferencesApi.js"

const CATEGORIES = [
  { key: "activity", label: "Tasks, projects, and documents" },
  { key: "messages", label: "Messages" },
  { key: "meetings", label: "Meetings and calls" },
  { key: "finance", label: "Invoices, payments, and salary" },
  { key: "reminders", label: "Deadline and meeting reminders" },
]

export default function NotificationPreferences() {
  const { profile } = useAuth()
  const toast = useToast()
  const [status, setStatus] = useState("loading")
  const [prefs, setPrefs] = useState(PREFERENCE_DEFAULTS)
  const [message, setMessage] = useState("")
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    let active = true
    fetchNotificationPreferences(profile?.id).then((result) => {
      if (!active) return
      setPrefs(result.prefs)
      setStatus(result.status)
      setMessage(result.message)
    })
    return () => {
      active = false
    }
  }, [profile?.id])

  function toggle(key) {
    setPrefs((current) => ({ ...current, [key]: !current[key] }))
  }

  async function save(event) {
    event.preventDefault()
    if (saving) return
    setSaving(true)
    const result = await saveNotificationPreferences(profile?.id, prefs)
    setSaving(false)
    setMessage(result.message)
    if (result.ok) toast.success(result.message)
    else toast.error(result.message)
  }

  return (
    <section className="card card-pad stack">
      <h2>Notification preferences</h2>
      <p className="stat-hint">
        Optional alerts can be turned off for this account. Account approval and rejection notices stay on.
        Defaults keep every optional in-app and email channel enabled.
      </p>
      {status === "loading" ? <LoadingState label="Loading notification preferences" /> : null}
      {status === "error" ? <p className="form-banner">{message || "Notification preferences could not be loaded."}</p> : null}
      {status === "ready" ? (
        <form className="stack" onSubmit={save}>
          {CATEGORIES.map((category) => (
            <fieldset key={category.key} className="stack">
              <legend>{category.label}</legend>
              <label className="check-row">
                <input
                  type="checkbox"
                  checked={Boolean(prefs[`in_app_${category.key}`])}
                  onChange={() => toggle(`in_app_${category.key}`)}
                />
                In-app
              </label>
              <label className="check-row">
                <input
                  type="checkbox"
                  checked={Boolean(prefs[`email_${category.key}`])}
                  onChange={() => toggle(`email_${category.key}`)}
                />
                Email
              </label>
            </fieldset>
          ))}
          {message ? <p className="save-note">{message}</p> : null}
          <div className="form-actions">
            <PrimaryButton type="submit" loading={saving}>
              Save notification preferences
            </PrimaryButton>
          </div>
        </form>
      ) : null}
    </section>
  )
}

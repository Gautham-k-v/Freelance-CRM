import { useMemo, useState } from "react"
import PrimaryButton from "./PrimaryButton.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { isIanaTimeZone, supportedTimeZones, updateAccountTimezone } from "../lib/timezoneApi.js"

export default function TimezoneSettings() {
  const { profile, refreshProfile } = useAuth()
  const toast = useToast()
  const zones = useMemo(() => {
    const listed = supportedTimeZones()
    const current = profile?.timezone
    return current && !listed.includes(current) ? [current, ...listed] : listed
  }, [profile?.timezone])
  const [draft, setDraft] = useState(null)
  const timeZone = draft ?? profile?.timezone ?? "UTC"
  const [message, setMessage] = useState("")
  const [saving, setSaving] = useState(false)

  async function save(event) {
    event.preventDefault()
    if (!isIanaTimeZone(timeZone)) {
      setMessage("Choose a valid IANA timezone.")
      return
    }
    setSaving(true)
    setMessage("")
    const result = await updateAccountTimezone(profile?.id, timeZone)
    setSaving(false)
    if (!result.ok) {
      setMessage(result.message)
      toast.error(result.message)
      return
    }
    await refreshProfile()
    setMessage("Timezone saved.")
    toast.success("Timezone saved.")
  }

  return (
    <section className="card card-pad stack">
      <h2>Timezone</h2>
      <p>Deadline reminders use this timezone. Date-only deadlines stay on the stored calendar date. Meeting times stay on their scheduled timestamps.</p>
      <form className="stack" onSubmit={save}>
        <div className="field">
          <label htmlFor="account-timezone">IANA timezone</label>
          <select id="account-timezone" value={timeZone} onChange={(event) => setDraft(event.target.value)}>
            {zones.map((zone) => (
              <option key={zone} value={zone}>
                {zone}
              </option>
            ))}
          </select>
        </div>
        {message ? <p className="save-note">{message}</p> : null}
        <div className="form-actions">
          <PrimaryButton type="submit" disabled={saving}>
            Save timezone
          </PrimaryButton>
        </div>
      </form>
    </section>
  )
}

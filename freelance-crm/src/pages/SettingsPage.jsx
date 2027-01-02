import { useEffect, useState } from "react"
import { Navigate, useNavigate } from "react-router-dom"
import LoadingState from "../components/LoadingState.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import FailedEmailQueue from "../components/FailedEmailQueue.jsx"
import NotificationPreferences from "../components/NotificationPreferences.jsx"
import TimezoneSettings from "../components/TimezoneSettings.jsx"
import TeamAccess from "../components/TeamAccess.jsx"
import ChangePasswordForm from "../components/ChangePasswordForm.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { roleLabel } from "../lib/roles.js"
import { fetchWorkspaceTaxSettings, updateWorkspaceTaxSettings, validateWorkspaceTaxSettings } from "../lib/taxSettingsApi.js"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function SettingsPage() {
  const { profile: account, signOut, updateAccountName } = useAuth()
  const toast = useToast()
  const navigate = useNavigate()
  const [accountName, setAccountName] = useState(account?.full_name || "")
  const [accountMessage, setAccountMessage] = useState("")
  const [savingAccount, setSavingAccount] = useState(false)
  usePageTitle("Settings")

  if (account?.role === "employer") {
    return <Navigate to="/company/security" replace />
  }

  async function saveAccount(event) {
    event.preventDefault()
    if (savingAccount) return
    if (!accountName.trim()) {
      setAccountMessage("Name is required.")
      return
    }
    setSavingAccount(true)
    const message = await updateAccountName(accountName.trim())
    setSavingAccount(false)
    setAccountMessage(message || "Account name saved.")
    if (!message) toast.success("Account name saved.")
    else toast.error(message)
  }

  async function onSignOut() {
    await signOut()
    navigate("/login", { replace: true })
  }

  return (
    <div className="stack settings-layout">
      <PageHeader title="Settings" subtitle="The name and role stored on your Supabase account." />
      <section className="card card-pad stack">
        <h2>Signed-in account</h2>
        <p>
          {account?.email} · {roleLabel(account?.role)}
        </p>
        <form className="stack" onSubmit={saveAccount}>
          <div className="field">
            <label htmlFor="account-name">Account name</label>
            <input id="account-name" value={accountName} onChange={(event) => setAccountName(event.target.value)} />
          </div>
          {accountMessage ? <p className="save-note">{accountMessage}</p> : null}
          <div className="form-actions">
            <PrimaryButton type="submit" disabled={savingAccount}>
              {savingAccount ? "Saving…" : "Save account name"}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" onClick={onSignOut}>
              Sign out
            </button>
          </div>
        </form>
      </section>
      <section className="card card-pad stack">
        <h2>Password</h2>
        <p>Confirm the current password before saving a new one.</p>
        <ChangePasswordForm />
      </section>
      <TimezoneSettings />
      <NotificationPreferences />
      {account?.role === "admin" ? <InvoiceTaxSettings /> : null}
      {account?.role === "admin" ? <TeamAccess /> : null}
      {account?.role === "admin" ? <FailedEmailQueue /> : null}
    </div>
  )
}

function InvoiceTaxSettings() {
  const toast = useToast()
  const [status, setStatus] = useState("loading")
  const [rate, setRate] = useState("0")
  const [label, setLabel] = useState("Tax")
  const [errors, setErrors] = useState({})
  const [message, setMessage] = useState("")
  const [tone, setTone] = useState("success")
  const [saving, setSaving] = useState(false)

  useEffect(() => {
    let active = true
    fetchWorkspaceTaxSettings().then((result) => {
      if (!active) return
      if (!result.ok) {
        setStatus("error")
        setTone("error")
        setMessage(result.message || "Tax settings could not be loaded.")
        return
      }
      setRate(result.settings.defaultTaxRate)
      setLabel(result.settings.taxLabel)
      setStatus("ready")
    })
    return () => {
      active = false
    }
  }, [])

  async function save(event) {
    event.preventDefault()
    const nextErrors = validateWorkspaceTaxSettings(rate, label)
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length) return
    setSaving(true)
    setMessage("")
    const result = await updateWorkspaceTaxSettings(rate, label)
    setSaving(false)
    if (!result.ok) {
      setErrors(result.errors || {})
      setTone("error")
      setMessage(result.message || "Tax settings could not be saved.")
      return
    }
    setRate(result.settings.defaultTaxRate)
    setLabel(result.settings.taxLabel)
    setErrors({})
    setTone("success")
    setMessage("Tax settings saved.")
    toast.success("Tax settings saved.")
  }

  return (
    <section className="card card-pad stack">
      <h2>Invoice Tax Settings</h2>
      <p className="stat-hint">This default applies to a new invoice. Saved invoices keep the tax rate stored on them.</p>
      {status === "loading" ? <LoadingState label="Loading tax settings" /> : null}
      {status === "error" ? <div className="form-banner">{message}</div> : null}
      {status === "ready" ? (
        <form className="stack" onSubmit={save}>
          <div className={`field ${errors.defaultTaxRate ? "has-error" : ""}`.trim()}>
            <label htmlFor="workspace-tax-rate">Default tax rate (%)</label>
            <input
              id="workspace-tax-rate"
              inputMode="decimal"
              value={rate}
              disabled={saving}
              onChange={(event) => setRate(event.target.value)}
            />
            {errors.defaultTaxRate ? <p className="field-error">{errors.defaultTaxRate}</p> : null}
          </div>
          <div className={`field ${errors.taxLabel ? "has-error" : ""}`.trim()}>
            <label htmlFor="workspace-tax-label">Tax label</label>
            <input
              id="workspace-tax-label"
              maxLength={40}
              value={label}
              disabled={saving}
              onChange={(event) => setLabel(event.target.value)}
            />
            {errors.taxLabel ? <p className="field-error">{errors.taxLabel}</p> : null}
          </div>
          {message ? <p className={tone === "error" ? "form-banner" : "save-note"}>{message}</p> : null}
          <div className="form-actions">
            <PrimaryButton type="submit" disabled={saving}>{saving ? "Saving…" : "Save tax settings"}</PrimaryButton>
          </div>
        </form>
      ) : null}
    </section>
  )
}

import { useState } from "react"
import { useNavigate } from "react-router-dom"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import TeamAccess from "../components/TeamAccess.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { roleLabel } from "../lib/roles.js"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function SettingsPage() {
  const { profile: account, signOut, updateAccountName } = useAuth()
  const navigate = useNavigate()
  const [accountName, setAccountName] = useState(account?.full_name || "")
  const [accountMessage, setAccountMessage] = useState("")
  usePageTitle("Settings")

  async function saveAccount(event) {
    event.preventDefault()
    if (!accountName.trim()) {
      setAccountMessage("Name is required.")
      return
    }
    const message = await updateAccountName(accountName.trim())
    setAccountMessage(message || "Account name saved.")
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
            <PrimaryButton type="submit">Save account name</PrimaryButton>
            <button type="button" className="btn btn-secondary" onClick={onSignOut}>
              Sign out
            </button>
          </div>
        </form>
      </section>
      {account?.role === "admin" ? <TeamAccess /> : null}
    </div>
  )
}

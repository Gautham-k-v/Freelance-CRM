import { useState } from "react"
import { Link } from "react-router-dom"
import { approvalBlockReason, accountOriginLabel } from "../../lib/accountReadiness.js"
import { accountStatusLabel } from "../../lib/accountStatus.js"
import { formatDate } from "../../utils/format.js"
import Modal from "../Modal.jsx"
import PrimaryButton from "../PrimaryButton.jsx"
import AccountAuditHistory from "./AccountAuditHistory.jsx"
import AccountReadinessIndicators from "./AccountReadinessIndicators.jsx"

const REASON_LIMIT = 500

export default function AccountReviewDialog({
  account,
  readinessState,
  saving,
  notice,
  onClose,
  onApprove,
  onReject,
}) {
  const [mode, setMode] = useState("review")
  const [reason, setReason] = useState("")
  const readiness = readinessState?.byId?.[account.userId]
  const blocked = approvalBlockReason(readinessState, account.userId)
  const reasonError = reason.trim().length > REASON_LIMIT ? "The rejection reason must be 500 characters or fewer." : ""

  function close() {
    if (!saving) onClose()
  }

  async function confirmApprove() {
    if (saving || blocked) return
    await onApprove()
  }

  async function confirmReject() {
    if (saving || reasonError) return
    await onReject(reason.trim())
  }

  return (
    <Modal
      title="Review account"
      subtitle="Check origin and credential readiness before approving or rejecting."
      onClose={close}
      wide
    >
      {notice ? <p className="form-banner">{notice}</p> : null}
      <dl className="meta-grid">
        <Info label="Full name" value={account.fullName} />
        <Info label="Email" value={account.email} />
        <Info label="Role" value={account.role} />
        <Info label="Registration origin" value={accountOriginLabel(account.origin)} />
        <Info label="Registration date" value={account.registeredAt ? formatDate(account.registeredAt) : ""} />
        <Info label="Current status" value={accountStatusLabel(account.status)} />
      </dl>
      <AccountReadinessIndicators readiness={readiness} readinessStatus={readinessState?.status} accountStatus={account.status} />
      {account.detailPath ? (
        <p>
          <Link className="text-link" to={account.detailPath}>Open account details</Link>
        </p>
      ) : null}
      <AccountAuditHistory userId={account.userId} />
      {mode === "review" ? (
        <div className="form-actions">
          <PrimaryButton type="button" disabled={saving || Boolean(blocked)} onClick={() => setMode("approve")}>
            Approve
          </PrimaryButton>
          <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setMode("reject")}>
            Reject
          </button>
          <button type="button" className="btn btn-ghost" disabled={saving} onClick={close}>
            Close
          </button>
        </div>
      ) : null}
      {blocked && mode === "review" ? <p className="readiness-reason">{blocked}</p> : null}
      {mode === "approve" ? (
        <div className="stack">
          <p>Approve this account? The workspace can open after approval.</p>
          <div className="form-actions">
            <PrimaryButton type="button" disabled={saving || Boolean(blocked)} onClick={confirmApprove}>
              {saving ? "Saving…" : "Confirm approval"}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setMode("review")}>
              Back
            </button>
          </div>
        </div>
      ) : null}
      {mode === "reject" ? (
        <div className="stack">
          <div className="field">
            <label htmlFor="rejection-reason">Rejection reason (optional)</label>
            <textarea
              id="rejection-reason"
              value={reason}
              maxLength={REASON_LIMIT}
              rows={3}
              onChange={(event) => setReason(event.target.value)}
            />
          </div>
          {reasonError ? <p className="readiness-reason">{reasonError}</p> : null}
          <div className="form-actions">
            <PrimaryButton type="button" disabled={saving || Boolean(reasonError)} onClick={confirmReject}>
              {saving ? "Saving…" : "Confirm rejection"}
            </PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setMode("review")}>
              Back
            </button>
          </div>
        </div>
      ) : null}
    </Modal>
  )
}

function Info({ label, value }) {
  return (
    <div>
      <dt>{label}</dt>
      <dd>{value || "Not stored"}</dd>
    </div>
  )
}

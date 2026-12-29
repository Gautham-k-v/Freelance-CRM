import { accountOriginLabel } from "../../lib/accountReadiness.js"
import { accountStatusLabel } from "../../lib/accountStatus.js"
import { formatDate } from "../../utils/format.js"

export function AccountOriginText({ origin, verified = true }) {
  if (!verified) return <span>Origin unavailable</span>
  return <span>{accountOriginLabel(origin)}</span>
}

export default function AccountReadinessIndicators({
  readiness,
  readinessStatus,
  compact = false,
  accountStatus = "",
}) {
  if (readinessStatus === "loading" || readinessStatus === "idle") {
    return <p className="readiness-line">Checking readiness…</p>
  }
  if (readinessStatus !== "ready" || !readiness) {
    return <p className="readiness-line">Readiness could not be verified.</p>
  }

  const pending = (accountStatus || readiness.status) === "pending_approval"
  const items = [
    ["Email", readiness.email_verified ? "Verified" : "Not verified"],
    ["Password", readiness.password_ready ? "Ready" : "Not ready"],
    ["Google", readiness.google_ready ? "Ready" : "Not ready"],
  ]
  if (!compact || pending) {
    items.push(["Approval", readiness.approval_eligible ? "Eligible" : "Not eligible"])
  }

  const showReason = Boolean(!compact && !readiness.approval_eligible && readiness.ineligible_reason)
  const reasonClass = pending ? "readiness-reason" : "readiness-line"

  return (
    <div className={compact ? "readiness-compact" : "readiness-block"}>
      <ul className="readiness-list">
        {items.map(([label, value]) => (
          <li key={label}>
            <span>{label}</span>
            <strong>{value}</strong>
          </li>
        ))}
      </ul>
      {!compact && readiness.registered_at ? (
        <p className="readiness-line">Registered {formatDate(readiness.registered_at)}</p>
      ) : null}
      {!compact && readiness.status ? (
        <p className="readiness-line">Status {accountStatusLabel(readiness.status)}</p>
      ) : null}
      {showReason ? (
        <p className={reasonClass}>{readiness.ineligible_reason}</p>
      ) : null}
    </div>
  )
}

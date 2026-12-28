import { useEffect, useState } from "react"
import LoadingState from "./LoadingState.jsx"
import PrimaryButton from "./PrimaryButton.jsx"
import { fetchDeliveryProblems, requeueFailedEmail } from "../lib/emailOutboxApi.js"
import { formatDateTime } from "../utils/format.js"

const STATE_LABELS = {
  failed: "Delivery failed",
  missing_outbox: "No queue row",
}

const CATEGORY_LABELS = {
  timeout: "The provider timed out.",
  network: "The provider could not be reached.",
  invalid_api_key: "The email provider rejected the server key.",
  provider_rate_limited: "The email provider limited sending.",
  provider_unavailable: "The email provider was unavailable.",
  sender_not_verified: "The sender address is not verified.",
  recipient_restricted: "The provider restricted the recipient.",
  invalid_request: "The provider rejected the message.",
  provider_rejected: "The provider rejected the message.",
  delivery_failed: "Delivery failed.",
  enqueue_failed: "The notification was saved, but the email queue did not accept it.",
  outbox_missing: "An email was queued, but its queue row is no longer stored.",
}

export default function FailedEmailQueue() {
  const [rows, setRows] = useState([])
  const [status, setStatus] = useState("loading")
  const [notice, setNotice] = useState("")
  const [retryingId, setRetryingId] = useState("")
  const [hasMore, setHasMore] = useState(false)

  function applyPage(result, append) {
    const page = result.rows
    setRows((current) => (append ? [...current, ...page] : page))
    setHasMore(page.length === 50)
    setStatus(result.status)
  }

  useEffect(() => {
    let active = true
    fetchDeliveryProblems(null).then((result) => {
      if (!active) return
      applyPage(result, false)
    })
    return () => {
      active = false
    }
  }, [])

  async function loadOlder() {
    const last = rows[rows.length - 1]
    if (!last) return
    const result = await fetchDeliveryProblems({
      createdAt: last.created_at,
      notificationId: last.notification_id,
    })
    if (result.status !== "ready") {
      setStatus(result.status)
      return
    }
    applyPage(result, true)
  }

  async function retry(outboxId) {
    if (!outboxId || retryingId) return
    setRetryingId(outboxId)
    const result = await requeueFailedEmail(outboxId)
    setRetryingId("")
    setNotice(result.message)
    if (!result.ok) return
    const refreshed = await fetchDeliveryProblems(null)
    applyPage(refreshed, false)
  }

  return (
    <section className="card card-pad stack">
      <h2>Notification email delivery</h2>
      <p className="stat-hint">
        An active admin can see a failed delivery or a notification that has no email queue row.
        A notification saved without an email address, and an older notification with no recorded queue result, are not listed as errors.
        A missing queue row is not rebuilt, because the original recipient address is not stored on the notification.
      </p>
      {notice ? <p className="form-banner">{notice}</p> : null}
      {status === "loading" ? <LoadingState label="Loading delivery problems" /> : null}
      {status === "unavailable" ? <p>Notification delivery review is not ready yet.</p> : null}
      {status === "ready" && rows.length === 0 ? <p>No notification email problems are waiting.</p> : null}
      {status === "ready" && rows.length > 0 ? (
        <ul className="plain-list">
          {rows.map((row) => (
            <li key={row.notification_id}>
              <div>
                <strong>{STATE_LABELS[row.delivery_state] || "Delivery needs review"}</strong>
                <p className="stat-hint">
                  {row.event_type || "notification"}
                  {" · "}
                  {CATEGORY_LABELS[row.error_category] || "Delivery needs review."}
                  {" · "}
                  {row.created_at ? formatDateTime(row.created_at) : "Date unavailable"}
                </p>
                <p className="stat-hint">{row.notification_id}</p>
              </div>
              {row.delivery_state === "failed" && row.outbox_id ? (
                <PrimaryButton type="button" disabled={Boolean(retryingId)} onClick={() => retry(row.outbox_id)}>
                  {retryingId === row.outbox_id ? "Queuing…" : "Queue again"}
                </PrimaryButton>
              ) : null}
            </li>
          ))}
        </ul>
      ) : null}
      {status === "ready" && hasMore ? (
        <PrimaryButton type="button" onClick={loadOlder}>Load older problems</PrimaryButton>
      ) : null}
    </section>
  )
}

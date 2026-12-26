import { useEffect, useState } from "react"
import { fetchOwnDecisionNotice } from "../../lib/accountDecisionNotice.js"
import { formatDateTime } from "../../utils/format.js"

export default function AccountDecisionNotice({ status, userId }) {
  const [result, setResult] = useState({ status: "loading", notice: null, message: "" })
  const show = status === "pending_approval" || status === "rejected"

  useEffect(() => {
    if (!show) return undefined
    let active = true
    fetchOwnDecisionNotice(userId).then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [show, status, userId])

  if (!show) return null
  if (result.status === "loading") {
    return <p className="auth-status" role="status">Checking for an account decision…</p>
  }
  if (result.status === "error") {
    return <p className="auth-status">{result.message}</p>
  }
  if (result.status !== "ready" || !result.notice) return null

  return (
    <div className="decision-notice" role="status">
      <strong>{result.notice.title}</strong>
      {result.notice.body ? <p>{result.notice.body}</p> : null}
      {result.notice.created_at ? <p>{formatDateTime(result.notice.created_at)}</p> : null}
    </div>
  )
}

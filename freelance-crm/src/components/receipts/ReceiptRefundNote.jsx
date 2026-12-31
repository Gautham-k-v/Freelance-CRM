import { receiptRefundSummary } from "../../lib/receiptsApi.js"

export default function ReceiptRefundNote({ receipt, refunds, compact = false }) {
  const summary = receiptRefundSummary(receipt, refunds)
  if (compact) {
    return <span>{summary === "Original payment" ? "Original payment" : summary}</span>
  }
  return (
    <p>
      <strong>Payment record:</strong> Original payment receipt
      {summary !== "Original payment" ? ` · ${summary}` : ""}
    </p>
  )
}

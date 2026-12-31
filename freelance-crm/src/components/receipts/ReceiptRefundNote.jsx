import { receiptRefundSummary } from "../../lib/receiptsApi.js"

export default function ReceiptRefundNote({ receipt, refunds }) {
  const summary = receiptRefundSummary(receipt, refunds)
  return (
    <p>
      <strong>Payment record:</strong> Original payment receipt
      {summary !== "Original payment" ? ` · ${summary}` : ""}
    </p>
  )
}

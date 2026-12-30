import { useState } from "react"
import Button from "../Button.jsx"
import { downloadPaymentReceipt, initiateReceiptDownload } from "../../lib/receiptsApi.js"

export default function ReceiptDownloadButton({ receipt, disabled = false }) {
  const [busy, setBusy] = useState(false)
  const [message, setMessage] = useState("")
  const ready = receipt?.receipt_status === "generated"

  async function download() {
    if (!ready || !receipt?.id) return
    setBusy(true)
    setMessage("")
    const prepared = await downloadPaymentReceipt(receipt.id)
    setBusy(false)
    if (!prepared.ok) {
      setMessage(prepared.message)
      return
    }
    initiateReceiptDownload(prepared.url, prepared.filename)
    setMessage("Download started. If the file does not appear, use this button again.")
  }

  return (
    <div className="stack">
      <Button
        variant="secondary"
        size="sm"
        onClick={download}
        loading={busy}
        disabled={disabled || !ready}
        aria-label={ready ? `Download receipt ${receipt.receipt_number}` : "Receipt is not ready to download"}
      >
        Download receipt
      </Button>
      {message ? <p role="status">{message}</p> : null}
    </div>
  )
}

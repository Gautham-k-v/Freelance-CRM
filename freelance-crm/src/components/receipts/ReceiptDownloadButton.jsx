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
    if (!prepared.ok) {
      setBusy(false)
      setMessage(prepared.message)
      return
    }
    const started = await initiateReceiptDownload(prepared.url, prepared.filename)
    setBusy(false)
    if (!started.ok) {
      setMessage(started.message || "The receipt file could not be retrieved. Use Download receipt to try again.")
      return
    }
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
        aria-label={
          ready
            ? `Download receipt ${receipt.receipt_number}`
            : receipt?.receipt_number
              ? `Download receipt ${receipt.receipt_number}. Receipt is not ready to download`
              : "Download receipt. Receipt is not ready to download"
        }
      >
        Download receipt
      </Button>
      {message ? <p role="status">{message}</p> : null}
    </div>
  )
}

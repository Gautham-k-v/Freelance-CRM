import { useEffect, useRef, useState } from "react"
import StatusBadge from "../StatusBadge.jsx"
import ReceiptDownloadButton from "./ReceiptDownloadButton.jsx"
import ReceiptRefundNote from "./ReceiptRefundNote.jsx"
import {
  downloadPaymentReceipt,
  fetchPaymentReceiptForRequest,
  fetchReceiptRefunds,
  hasAutoDownloadedReceipt,
  initiateReceiptDownload,
  markAutoDownloadedReceipt,
  receiptFailureMessage,
  receiptStatusLabel,
} from "../../lib/receiptsApi.js"

const POLL_MS = 1500
const MAX_POLLS = 20

export default function ReceiptPreparation({ requestId, paymentRecorded }) {
  const [receipt, setReceipt] = useState(null)
  const [refunds, setRefunds] = useState([])
  const [status, setStatus] = useState(paymentRecorded ? "loading" : "idle")
  const [message, setMessage] = useState("")
  const polls = useRef(0)
  const autoStarted = useRef(false)

  useEffect(() => {
    if (!paymentRecorded || !requestId) return undefined
    let active = true
    let timer = 0

    async function load() {
      const next = await fetchPaymentReceiptForRequest(requestId)
      if (!active) return next
      if (next.status === "error") {
        setStatus("error")
        setMessage(next.message)
        return next
      }
      setReceipt(next.row)
      setStatus(next.row ? "ready" : "missing")
      if (next.row) {
        const refundResult = await fetchReceiptRefunds([next.row])
        if (active) setRefunds(refundResult.rows || [])
      }
      return next
    }

    async function poll() {
      const next = await load()
      if (!active) return
      const current = next?.row
      if (current?.receipt_status === "generated" || current?.receipt_status === "terminal_failed") return
      polls.current += 1
      if (polls.current >= MAX_POLLS) {
        setMessage("Receipt preparation is still in progress. You can download it later from Receipts.")
        return
      }
      timer = window.setTimeout(poll, POLL_MS)
    }

    poll()
    return () => {
      active = false
      window.clearTimeout(timer)
    }
  }, [paymentRecorded, requestId])

  useEffect(() => {
    if (!receipt || receipt.receipt_status !== "generated" || autoStarted.current) return
    if (hasAutoDownloadedReceipt(receipt.id)) return
    autoStarted.current = true
    markAutoDownloadedReceipt(receipt.id)
    downloadPaymentReceipt(receipt.id).then(async (prepared) => {
      if (!prepared.ok) {
        setMessage("The receipt is ready. Use Download receipt if the automatic download did not start.")
        return
      }
      const started = await initiateReceiptDownload(prepared.url, prepared.filename)
      if (!started.ok) {
        setMessage(started.message || "The receipt is ready. Use Download receipt if the automatic download did not start.")
        return
      }
      setMessage("Receipt download started. If the browser blocked it, use Download receipt.")
    })
  }, [receipt])

  if (!paymentRecorded) return null
  if (status === "loading") return <p role="status">Payment recorded. Preparing your receipt.</p>
  if (status === "error") {
    return <p role="status">Payment recorded. The receipt status could not be loaded. You can try Receipts later.</p>
  }

  const label = receiptStatusLabel(receipt?.receipt_status)
  const failure = receiptFailureMessage(receipt?.receipt_status)

  return (
    <section className="card card-pad stack" aria-label="Payment receipt">
      <h2>Payment receipt</h2>
      {receipt ? (
        <>
          <p><strong>Receipt number:</strong> {receipt.receipt_number}</p>
          <p><strong>Status:</strong> <StatusBadge status={label} /></p>
          <ReceiptRefundNote receipt={receipt} refunds={refunds} />
        </>
      ) : (
        <p>Payment recorded. Receipt preparation will continue even if you leave this page.</p>
      )}
      {failure ? <p role="status">{failure}</p> : null}
      {message ? <p role="status">{message}</p> : null}
      {receipt ? <ReceiptDownloadButton receipt={receipt} /> : null}
    </section>
  )
}

import { describe, expect, it } from "vitest"
import {
  autoDownloadStorageKey,
  initiateReceiptDownload,
  receiptFailureMessage,
  receiptStatusLabel,
} from "../lib/receiptsApi.js"

describe("receipt status labels", () => {
  it("keeps payment success distinct from receipt preparation failure", () => {
    expect(receiptStatusLabel("generated")).toBe("Ready")
    expect(receiptStatusLabel("pending")).toBe("Preparing")
    expect(receiptFailureMessage("terminal_failed")).toMatch(/payment is recorded/i)
    expect(receiptFailureMessage("terminal_failed")).not.toMatch(/payment failed/i)
    expect(autoDownloadStorageKey("abc")).toBe("receipt-auto-download:abc")
  })
})

describe("receipt download initiation", () => {
  it("rejects internal Docker signed URLs before claiming a download started", async () => {
    const result = await initiateReceiptDownload(
      "http://kong:8000/storage/v1/object/sign/payment-receipts/receipts/77a92e82-44e4-4a17-9453-8152deb18689/RCT-2026-0008.pdf?token=abc",
      "RCT-2026-0008.pdf",
    )
    expect(result.ok).toBe(false)
    expect(result.message).toMatch(/not valid/i)
  })
})

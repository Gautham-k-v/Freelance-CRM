import { describe, expect, it } from "vitest"
import {
  autoDownloadStorageKey,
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

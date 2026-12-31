import { describe, expect, it } from "vitest"
import { generatePaymentReceiptPdf } from "../../scripts/lib/generatePaymentReceiptPdf.mjs"
import { extractPdfText } from "../../scripts/lib/extractPdfText.mjs"

describe("payment receipt PDF", () => {
  it("generates a valid PDF with snapshot amounts and without tax-invoice labeling", async () => {
    const bytes = await generatePaymentReceiptPdf({
      receipt_number: "RCT-2026-0099",
      business_name: "Freelance CRM",
      client_name: "Very Long Client Name For Wrapping Acceptance Across The Receipt Layout",
      client_company: "Example Studio",
      client_address: "Line one of a multiline billing address that should wrap cleanly Second line",
      project_name: "A deliberately long project name used to verify wrapping on the payment receipt",
      invoice_number: "INV-2026-0001",
      request_number: "PR-2026-0001",
      payment_date: "2026-12-31",
      amount: "1234567.89",
      currency: "INR",
      payment_method: "upi",
      razorpay_payment_id: "pay_TESTPDFCONTENT",
      invoice_total: "2000000.00",
      previous_collected_amount: "100000.00",
      remaining_balance: "665432.11",
    })
    expect(String.fromCharCode(...bytes.slice(0, 4))).toBe("%PDF")
    expect(bytes.byteLength).toBeGreaterThan(1000)
    expect(bytes.byteLength).toBeLessThanOrEqual(5242880)
    const extracted = extractPdfText(bytes)
    expect(extracted).toContain("RCT-2026-0099")
    expect(extracted).toContain("INV-2026-0001")
    expect(extracted).toContain("INR 12,34,567.89")
    expect(extracted).toContain("INR 6,65,432.11")
    expect(extracted).toContain("not a tax invoice")
    expect(extracted).not.toMatch(/GST tax invoice/i)
    expect(extracted).not.toContain("CVV")
  })

  it("wraps unspaced values, preserves multiline addresses, and keeps Latin Unicode", async () => {
    const bytes = await generatePaymentReceiptPdf({
      receipt_number: "RCT-2026-0104",
      business_name: "José Müller Café",
      client_name: "ClientWithoutSpacesABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ClientWithoutSpacesABCDEFGHIJKLMNOPQRSTUVWXYZ",
      client_address: "Line one of the billing address\nSecond line of the billing address",
      project_name: "ProjectWithoutSpacesABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ProjectWithoutSpacesABCDEFGHIJKLMNOPQRSTUVWXYZ",
      invoice_number: "INV-2026-0104",
      payment_date: "2026-12-31",
      amount: "10.00",
      currency: "INR",
      invoice_total: "10.00",
      previous_collected_amount: "0.00",
      remaining_balance: "0.00",
    })
    const extracted = extractPdfText(bytes)
    expect(extracted).toContain("José Müller Café")
    expect(extracted).toContain("Line one of the billing address")
    expect(extracted).toContain("Second line of the billing address")
    expect(extracted).toContain("ClientWithoutSpacesABCDEFGHIJKLMNOPQRSTUVWXYZ")
    expect(bytes.byteLength).toBeLessThanOrEqual(5242880)
  })

  it("refuses unsupported scripts instead of emitting a misleading receipt", async () => {
    await expect(generatePaymentReceiptPdf({
      receipt_number: "RCT-2026-0106",
      business_name: "Freelance CRM",
      client_name: "ग्राहक",
      invoice_number: "INV-2026-0106",
      payment_date: "2026-12-31",
      amount: "10.00",
      currency: "INR",
      invoice_total: "10.00",
      previous_collected_amount: "0.00",
      remaining_balance: "0.00",
    })).rejects.toThrow("unsupported_receipt_characters")
  })
})

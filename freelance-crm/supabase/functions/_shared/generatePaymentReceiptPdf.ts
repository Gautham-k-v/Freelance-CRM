import { PDFDocument, rgb } from "https://esm.sh/pdf-lib@1.17.1"
import fontkit from "https://esm.sh/@pdf-lib/fontkit@1.1.1"
import { NOTO_SANS_REGULAR_BASE64 } from "./notoSansRegularFont.ts"

export type ReceiptPdfSnapshot = {
  receipt_number: string
  business_name: string
  business_email?: string | null
  business_phone?: string | null
  business_address?: string | null
  client_name: string
  client_company?: string | null
  client_address?: string | null
  client_email?: string | null
  project_name?: string | null
  invoice_number?: string | null
  request_number?: string | null
  payment_date: string
  amount: string | number
  currency: string
  payment_method?: string | null
  razorpay_payment_id?: string | null
  invoice_total: string | number
  previous_collected_amount: string | number
  remaining_balance: string | number
}

const PAGE_WIDTH = 595.28
const PAGE_HEIGHT = 841.89
const MARGIN = 48
const CONTENT_WIDTH = PAGE_WIDTH - MARGIN * 2

function money(value: string | number) {
  const raw = String(value ?? "0").trim()
  const negative = raw.startsWith("-")
  const unsigned = negative ? raw.slice(1) : raw
  const match = unsigned.match(/^(\d+)(?:\.(\d{1,2}))?$/)
  if (!match) return "INR 0.00"
  const whole = match[1].replace(/^0+(?=\d)/, "")
  const frac = `${match[2] || ""}00`.slice(0, 2)
  const lastThree = whole.slice(-3)
  const rest = whole.slice(0, -3)
  const grouped = rest ? `${rest.replace(/\B(?=(\d{2})+(?!\d))/g, ",")},${lastThree}` : lastThree
  return `INR ${negative ? "-" : ""}${grouped}.${frac}`
}

function text(value: unknown) {
  return String(value ?? "")
    .replace(/\r\n/g, "\n")
    .replace(/[^\S\n]+/g, " ")
    .replace(/\n{3,}/g, "\n\n")
    .trim()
}

function receiptTextValues(snapshot: ReceiptPdfSnapshot) {
  return [
    snapshot.business_name,
    snapshot.business_email,
    snapshot.business_phone,
    snapshot.business_address,
    snapshot.client_name,
    snapshot.client_company,
    snapshot.client_address,
    snapshot.client_email,
    snapshot.project_name,
    snapshot.invoice_number,
    snapshot.request_number,
    snapshot.receipt_number,
    snapshot.payment_date,
    snapshot.currency,
    snapshot.payment_method,
    snapshot.razorpay_payment_id,
  ]
}

function assertSupportedReceiptText(snapshot: ReceiptPdfSnapshot, fontBytes: Uint8Array) {
  const kit = fontkit as { create: (bytes: Uint8Array) => { hasGlyphForCodePoint: (code: number) => boolean } }
  const font = kit.create(fontBytes)
  for (const value of receiptTextValues(snapshot)) {
    for (const char of text(value)) {
      if (char === "\n") continue
      const code = char.codePointAt(0)
      if (code == null) continue
      if (!font.hasGlyphForCodePoint(code)) {
        throw new Error("unsupported_receipt_characters")
      }
    }
  }
}

function breakToken(
  token: string,
  font: { widthOfTextAtSize: (input: string, size: number) => number },
  size: number,
  width: number,
) {
  if (font.widthOfTextAtSize(token, size) <= width) return [token]
  const parts: string[] = []
  let current = ""
  for (const char of token) {
    const next = current + char
    if (current && font.widthOfTextAtSize(next, size) > width) {
      parts.push(current)
      current = char
    } else {
      current = next
    }
  }
  if (current) parts.push(current)
  return parts
}

function wrap(
  value: string,
  font: { widthOfTextAtSize: (input: string, size: number) => number },
  size: number,
  width: number,
) {
  const paragraphs = text(value).split("\n")
  const lines: string[] = []
  for (const paragraph of paragraphs) {
    const words = paragraph.split(" ").filter(Boolean)
    if (words.length === 0) {
      lines.push("")
      continue
    }
    let current = ""
    for (const word of words) {
      for (const piece of breakToken(word, font, size, width)) {
        const next = current ? `${current} ${piece}` : piece
        if (current && font.widthOfTextAtSize(next, size) > width) {
          lines.push(current)
          current = piece
        } else {
          current = next
        }
      }
    }
    if (current) lines.push(current)
  }
  return lines.filter((line, index, all) => line || (index > 0 && index < all.length - 1))
}

export async function generatePaymentReceiptPdf(snapshot: ReceiptPdfSnapshot) {
  const pdf = await PDFDocument.create()
  pdf.registerFontkit(fontkit)
  const fontBytes = Uint8Array.from(atob(NOTO_SANS_REGULAR_BASE64), (char) => char.charCodeAt(0))
  assertSupportedReceiptText(snapshot, fontBytes)
  const font = await pdf.embedFont(fontBytes, { subset: true })
  let page = pdf.addPage([PAGE_WIDTH, PAGE_HEIGHT])
  let y = PAGE_HEIGHT - MARGIN

  const ensure = (needed: number) => {
    if (y - needed < MARGIN + 36) {
      page = pdf.addPage([PAGE_WIDTH, PAGE_HEIGHT])
      y = PAGE_HEIGHT - MARGIN
    }
  }

  const draw = (value: string, size: number, color = rgb(0.12, 0.16, 0.22), x = MARGIN) => {
    const lines = wrap(value, font, size, CONTENT_WIDTH - (x - MARGIN))
    for (const line of lines) {
      ensure(size + 6)
      page.drawText(line, { x, y, size, font, color })
      y -= size + 6
    }
  }

  const row = (label: string, value: string) => {
    const lines = wrap(value, font, 10, 300)
    ensure(18)
    page.drawText(label, { x: MARGIN, y, size: 10, font, color: rgb(0.35, 0.4, 0.46) })
    let rowY = y
    for (const line of lines) {
      if (rowY < MARGIN + 36) {
        page = pdf.addPage([PAGE_WIDTH, PAGE_HEIGHT])
        rowY = PAGE_HEIGHT - MARGIN
      }
      page.drawText(line, { x: MARGIN + 190, y: rowY, size: 10, font, color: rgb(0.12, 0.16, 0.22) })
      rowY -= 14
    }
    y = Math.min(y - 16, rowY - 2)
  }

  draw(text(snapshot.business_name) || "Freelance CRM", 18)
  if (snapshot.business_address) draw(snapshot.business_address, 10, rgb(0.35, 0.4, 0.46))
  const contact = [snapshot.business_email, snapshot.business_phone].map(text).filter(Boolean).join(" · ")
  if (contact) draw(contact, 10, rgb(0.35, 0.4, 0.46))
  y -= 8
  draw("Payment receipt", 16)
  draw("This document confirms a recorded payment. It is not a tax invoice.", 9, rgb(0.35, 0.4, 0.46))
  y -= 10

  row("Receipt number", text(snapshot.receipt_number))
  row("Payment date", text(snapshot.payment_date))
  row("Invoice", text(snapshot.invoice_number) || "Invoice")
  if (snapshot.request_number) row("Payment request", snapshot.request_number)
  if (snapshot.project_name) row("Project", snapshot.project_name)
  row("Client", snapshot.client_name)
  if (snapshot.client_company) row("Client company", snapshot.client_company)
  if (snapshot.client_address) row("Billing address", snapshot.client_address)
  if (snapshot.client_email) row("Client email", snapshot.client_email)
  row("Amount received", money(snapshot.amount))
  row("Currency", text(snapshot.currency) || "INR")
  if (snapshot.payment_method) row("Payment method", snapshot.payment_method)
  if (snapshot.razorpay_payment_id) row("Payment reference", snapshot.razorpay_payment_id)
  row("Invoice total", money(snapshot.invoice_total))
  row("Previously collected", money(snapshot.previous_collected_amount))
  row("This payment", money(snapshot.amount))
  row("Remaining balance", money(snapshot.remaining_balance))
  row("Status", "Payment recorded")

  y -= 16
  ensure(44)
  draw("System-generated payment receipt. Amounts are the financial snapshot at recording time.", 8, rgb(0.4, 0.44, 0.5))
  draw("Later payments, refunds, or profile changes do not rewrite this receipt.", 8, rgb(0.4, 0.44, 0.5))

  const bytes = await pdf.save()
  if (bytes.byteLength < 5 || String.fromCharCode(...bytes.slice(0, 4)) !== "%PDF") {
    throw new Error("The generated receipt is not a valid PDF.")
  }
  if (bytes.byteLength > 5242880) {
    throw new Error("The generated receipt exceeds the 5 MiB limit.")
  }
  return bytes
}

export async function sha256Hex(bytes: Uint8Array) {
  const digest = await crypto.subtle.digest("SHA-256", bytes)
  return Array.from(new Uint8Array(digest)).map((value) => value.toString(16).padStart(2, "0")).join("")
}

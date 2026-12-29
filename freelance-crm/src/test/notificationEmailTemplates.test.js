import { describe, expect, it } from "vitest"
import {
  escapeHtml,
  isSafeEmailAddress,
  notificationCategory,
  renderNotificationEmail,
  sanitizeHeader,
} from "../lib/notificationEmailTemplates.js"

describe("notification email templates", () => {
  it("escapes HTML and strips header line breaks", () => {
    expect(escapeHtml(`<script>alert("x")</script>`)).toBe("&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;")
    expect(sanitizeHeader("Hello\r\nBcc: evil@example.invalid")).toBe("Hello Bcc: evil@example.invalid")
  })

  it("rejects unsafe recipient addresses", () => {
    expect(isSafeEmailAddress("fixture@example.invalid")).toBe(true)
    expect(isSafeEmailAddress("bad\n@example.invalid")).toBe(false)
    expect(isSafeEmailAddress("missing-at")).toBe(false)
  })

  it("renders a sanitized HTML body and a plain-text fallback", () => {
    const rendered = renderNotificationEmail({
      subject: "Invoice due soon",
      body: "Pay <b>now</b>",
      templateKey: "invoice.due_soon",
      linkPath: "/portal/invoices",
    })
    expect(rendered.subject).toBe("Invoice due soon")
    expect(rendered.text).toContain("Pay <b>now</b>")
    expect(rendered.html).toContain("Pay &lt;b&gt;now&lt;/b&gt;")
    expect(rendered.html).not.toContain("<b>now</b>")
    expect(notificationCategory("payment.receipt")).toBe("finance")
  })
})

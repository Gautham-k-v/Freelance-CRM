const CATEGORY_LABELS = {
  account: "Account",
  activity: "Activity",
  messages: "Messages",
  meetings: "Meetings",
  finance: "Finance",
  reminders: "Reminders",
}

export function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;")
}

export function sanitizeHeader(value) {
  return String(value ?? "")
    .replace(/[\r\n]+/g, " ")
    .trim()
}

export function isSafeEmailAddress(value) {
  const email = String(value ?? "").trim()
  if (email.length < 3 || email.length > 320) return false
  if (/[\s\r\n]/.test(email)) return false
  const at = email.indexOf("@")
  return at > 0 && at < email.length - 1 && email.indexOf("@", at + 1) === -1
}

export function notificationCategory(eventType) {
  const event = String(eventType ?? "").toLowerCase()
  if (event.startsWith("account.")) return "account"
  if (event.startsWith("message.")) return "messages"
  if (event === "meeting.reminder" || event.endsWith(".due_soon") || event.endsWith(".overdue")) return "reminders"
  if (event.startsWith("meeting.")) return "meetings"
  if (event.startsWith("invoice.") || event.startsWith("payment.") || event.startsWith("salary.")) return "finance"
  return "activity"
}

export function renderNotificationEmail({ subject, body, templateKey, linkPath }) {
  const safeSubject = sanitizeHeader(subject) || "Freelance CRM notification"
  const safeBody = String(body ?? "").trim() || safeSubject
  const category = CATEGORY_LABELS[notificationCategory(templateKey)] || "Activity"
  const safeLink = typeof linkPath === "string" && linkPath.startsWith("/") && !linkPath.startsWith("//") ? linkPath : ""
  const text = [
    safeSubject,
    "",
    safeBody,
    safeLink ? `\nOpen: ${safeLink}` : "",
    "",
    "This message does not include private conversation text.",
  ]
    .filter((line, index, rows) => line !== "" || rows[index - 1] !== "")
    .join("\n")
    .trim()

  const html = `<!doctype html>
<html lang="en">
  <body style="margin:0;padding:24px;background:#f6f4ef;color:#1f1a17;font-family:Inter,Arial,sans-serif;">
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:560px;margin:0 auto;background:#ffffff;border:1px solid #e4ddd2;border-radius:16px;">
      <tr>
        <td style="padding:24px;">
          <p style="margin:0 0 8px;color:#6b625b;font-size:13px;">Freelance CRM · ${escapeHtml(category)}</p>
          <h1 style="margin:0 0 16px;font-size:22px;line-height:1.3;">${escapeHtml(safeSubject)}</h1>
          <p style="margin:0;white-space:pre-wrap;font-size:15px;line-height:1.5;">${escapeHtml(safeBody)}</p>
          ${
            safeLink
              ? `<p style="margin:20px 0 0;"><a href="${escapeHtml(safeLink)}" style="color:#3d4fd6;font-weight:600;">Open in Freelance CRM</a></p>`
              : ""
          }
          <p style="margin:20px 0 0;color:#6b625b;font-size:13px;">This message does not include private conversation text.</p>
        </td>
      </tr>
    </table>
  </body>
</html>`

  return { subject: safeSubject, text, html }
}

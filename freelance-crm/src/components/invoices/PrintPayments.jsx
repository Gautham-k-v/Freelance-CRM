import { INVOICE_PAYMENT_METHODS } from "../../lib/invoicesApi.js"
import { formatDate, formatInr } from "../../utils/format.js"

const METHOD_LABELS = Object.fromEntries(INVOICE_PAYMENT_METHODS)

function paymentMethodLabel(method) {
  if (!method) return "No method stored"
  return METHOD_LABELS[method] || method
}

export function PrintParty({ title, lines }) {
  const visible = lines.map((line) => String(line || "").trim()).filter(Boolean)
  if (visible.length === 0) return null
  return (
    <div>
      <h2>{title}</h2>
      {visible.map((line, index) => <p key={`${index}-${line}`}>{line}</p>)}
    </div>
  )
}

export function PrintPayments({ payments, view }) {
  const recorded = view.paid == null ? "—" : formatInr(view.paid / 100)
  return (
    <section className="invoice-payments">
      <h2>Payments</h2>
      {payments.length === 0 ? <p>No payments are stored for this invoice.</p> : (
        <table className="invoice-lines">
          <thead>
            <tr>
              <th>Payment</th>
              <th>Amount</th>
              <th>Status</th>
            </tr>
          </thead>
          <tbody>
            {payments.map((payment) => {
              const reference = payment.reference?.trim()
              const notes = payment.notes?.trim()
              return (
                <tr key={payment.id}>
                  <td>
                    <div>{payment.paid_on ? formatDate(payment.paid_on) : "No date stored"}</div>
                    <div>{paymentMethodLabel(payment.method)}</div>
                    {reference ? <div>Reference {reference}</div> : null}
                    {notes ? <div className="note-copy">{notes}</div> : null}
                  </td>
                  <td>{formatInr(payment.amount)}</td>
                  <td>{payment.status === "void" ? "Void" : "Recorded"}</td>
                </tr>
              )
            })}
          </tbody>
        </table>
      )}
      <div className="invoice-balance">
        <div><span>Total recorded payments</span><strong>{recorded}</strong></div>
        {view.notice ? <div><span>Balance</span><strong>{view.notice}</strong></div> : (
          <div><span>{view.dueLabel}</span><strong>{view.dueValue}</strong></div>
        )}
      </div>
    </section>
  )
}

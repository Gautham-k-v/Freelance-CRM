import { describe, expect, it } from "vitest"
import { emptyPaymentRequestForm, validatePaymentRequestForm } from "../lib/paymentRequestValidation.js"

const invoices = [
  { id: "inv-1", client_user_id: "client-1", project_id: 2, status: "sent" },
]

describe("payment request validation", () => {
  it("requires a client, sent invoice, and amount of at least 1.00", () => {
    const errors = validatePaymentRequestForm(emptyPaymentRequestForm(), invoices)
    expect(errors.clientUserId).toBeTruthy()
    expect(errors.invoiceId).toBeTruthy()
    expect(errors.amount).toBeTruthy()
  })

  it("accepts a partial request against the matching sent invoice", () => {
    const errors = validatePaymentRequestForm({
      clientUserId: "client-1",
      projectId: "2",
      invoiceId: "inv-1",
      purpose: "partial",
      amount: "25.50",
      description: "",
      dueDate: "",
    }, invoices)
    expect(errors).toEqual({})
  })
})

const CHECKOUT_SRC = "https://checkout.razorpay.com/v1/checkout.js"

let checkoutLoader = null
let activeCheckout = null

export function loadRazorpayCheckout() {
  if (window.Razorpay) return Promise.resolve(window.Razorpay)
  if (checkoutLoader) return checkoutLoader
  checkoutLoader = new Promise((resolve, reject) => {
    const existing = document.querySelector(`script[src="${CHECKOUT_SRC}"]`)
    if (existing) {
      existing.addEventListener("load", () => resolve(window.Razorpay))
      existing.addEventListener("error", () => reject(new Error("Razorpay Checkout could not be loaded.")))
      return
    }
    const script = document.createElement("script")
    script.src = CHECKOUT_SRC
    script.async = true
    script.onload = () => resolve(window.Razorpay)
    script.onerror = () => reject(new Error("Razorpay Checkout could not be loaded."))
    document.body.appendChild(script)
  })
  return checkoutLoader
}

export async function openRazorpayCheckout({ keyId, orderId, amount, currency, name, description, onSuccess, onDismiss, onFailure }) {
  if (activeCheckout) {
    throw new Error("A payment window is already open.")
  }
  const Razorpay = await loadRazorpayCheckout()
  return new Promise((resolve) => {
    const checkout = new Razorpay({
      key: keyId,
      order_id: orderId,
      amount,
      currency,
      name: name || "Freelance CRM",
      description: description || "Invoice payment",
      handler(response) {
        activeCheckout = null
        onSuccess?.(response)
        resolve({ status: "submitted", response })
      },
      modal: {
        ondismiss() {
          activeCheckout = null
          onDismiss?.()
          resolve({ status: "dismissed" })
        },
      },
    })
    checkout.on("payment.failed", (event) => {
      onFailure?.(event)
    })
    activeCheckout = checkout
    checkout.open()
  })
}

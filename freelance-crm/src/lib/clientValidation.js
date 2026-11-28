const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const PHONE = /^[0-9+().\-\s]{7,20}$/

export function emptyClientForm() {
  return {
    fullName: "",
    email: "",
    phone: "",
    companyName: "",
    website: "",
    address: "",
    notes: "",
    status: "active",
  }
}

export function formFromClient(client) {
  return {
    fullName: client.profile?.full_name || "",
    email: client.profile?.email || "",
    phone: client.profile?.phone || "",
    companyName: client.company_name || "",
    website: client.website || "",
    address: client.address || "",
    notes: client.notes || "",
    status: client.profile?.status || "active",
  }
}

export function validateClientForm(form) {
  const errors = {}
  if (!form.fullName.trim()) errors.fullName = "Name is required."
  if (!form.email.trim()) errors.email = "Email is required."
  else if (!EMAIL.test(form.email.trim())) errors.email = "Enter a valid email address."
  if (form.phone.trim() && !PHONE.test(form.phone.trim())) errors.phone = "Enter a phone number with 7 to 20 digits."
  if (form.website.trim() && !validWebsite(form.website.trim())) errors.website = "Enter a full website address, starting with https://."
  return errors
}

function validWebsite(value) {
  try {
    const url = new URL(value)
    return url.protocol === "http:" || url.protocol === "https:"
  } catch {
    return false
  }
}

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const PHONE = /^[0-9+().\-\s]{7,20}$/

export function emptyEmployerForm() {
  return {
    fullName: "",
    email: "",
    phone: "",
    companyName: "",
    website: "",
    address: "",
    companyDescription: "",
    notes: "",
    status: "active",
  }
}

export function formFromEmployer(employer) {
  return {
    fullName: employer.profile?.full_name || "",
    email: employer.profile?.email || "",
    phone: employer.profile?.phone || "",
    companyName: employer.company_name || "",
    website: employer.website || "",
    address: employer.address || "",
    companyDescription: employer.company_description || "",
    notes: employer.notes || "",
    status: employer.profile?.status || "active",
  }
}

export function validateEmployerForm(form) {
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

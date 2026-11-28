const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/
const PHONE = /^[0-9+().\-\s]{7,20}$/

export const EMPLOYMENT_TYPES = [
  ["full_time", "Full-time"],
  ["part_time", "Part-time"],
  ["contract", "Contract"],
  ["intern", "Intern"],
  ["freelancer", "Freelancer"],
]

export const PAY_TYPES = [
  ["monthly", "Monthly"],
  ["hourly", "Hourly"],
  ["per_project", "Per project"],
]

export const PROJECT_ROLES = [
  ["frontend", "Frontend Developer"],
  ["backend", "Backend Developer"],
  ["fullstack", "Full Stack Developer"],
  ["design", "UI/UX Designer"],
  ["qa", "QA Tester"],
  ["manager", "Project Manager"],
  ["devops", "DevOps Engineer"],
  ["other", "Other"],
]

export function labelFor(options, value) {
  return options.find(([key]) => key === value)?.[1] || value || "—"
}

export function emptyDeveloperForm() {
  return {
    fullName: "",
    email: "",
    phone: "",
    avatarUrl: "",
    designation: "",
    department: "",
    employmentType: "",
    skills: "",
    experience: "",
    dateJoined: "",
    payRate: "",
    payType: "",
    notes: "",
    status: "active",
  }
}

export function formFromDeveloper(developer) {
  return {
    fullName: developer.profile?.full_name || "",
    email: developer.profile?.email || "",
    phone: developer.profile?.phone || "",
    avatarUrl: developer.profile?.avatar_url || "",
    designation: developer.designation || "",
    department: developer.department || "",
    employmentType: developer.employment_type || "",
    skills: developer.skills || "",
    experience: developer.experience || "",
    dateJoined: developer.date_joined || "",
    payRate: developer.pay_rate == null ? "" : String(developer.pay_rate),
    payType: developer.pay_type || "",
    notes: developer.notes || "",
    status: developer.profile?.status || "active",
  }
}

export function validateDeveloperForm(form) {
  const errors = {}
  if (!form.fullName.trim()) errors.fullName = "Name is required."
  if (!form.email.trim()) errors.email = "Email is required."
  else if (!EMAIL.test(form.email.trim())) errors.email = "Enter a valid email address."
  if (form.phone.trim() && !PHONE.test(form.phone.trim())) errors.phone = "Enter a phone number with 7 to 20 digits."
  if (form.avatarUrl.trim() && !validUrl(form.avatarUrl.trim())) errors.avatarUrl = "Enter a full image address, starting with https://."
  if (form.payRate.trim() && !validPay(form.payRate.trim())) errors.payRate = "Enter a pay rate that is zero or greater."
  if (form.dateJoined && Number.isNaN(new Date(form.dateJoined).getTime())) errors.dateJoined = "Enter a valid date."
  return errors
}

function validPay(value) {
  const number = Number(value)
  return Number.isFinite(number) && number >= 0
}

function validUrl(value) {
  try {
    const url = new URL(value)
    return url.protocol === "http:" || url.protocol === "https:"
  } catch {
    return false
  }
}

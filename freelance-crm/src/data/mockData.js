export const LEAD_STATUSES = ["New", "Contacted", "Qualified", "Proposal", "Won", "Lost"]

export const LEAD_SOURCES = [
  "Website",
  "Referral",
  "LinkedIn",
  "Instagram",
  "Cold email",
  "Upwork",
  "Other",
]

export const PROJECT_STATUSES = ["In progress", "Review", "Completed", "On hold"]

export const PAYMENT_STATUSES = ["Paid", "Pending", "Overdue"]

export const profileSeed = {
  name: "Alex Morgan",
  email: "alex@northstudio.co",
  business: "North Studio",
}

export const clients = [
  {
    id: "c1",
    name: "Sofia Alvarez",
    company: "Atelier Sofia",
    email: "sofia@ateliersofia.com",
    phone: "+1 (305) 555-0188",
    location: "Miami, FL",
    website: "ateliersofia.com",
    since: "2026-01-14",
    status: "Active",
  },
  {
    id: "c2",
    name: "Elena Voss",
    company: "Voss Architecture",
    email: "elena@voss.arch",
    phone: "+1 (503) 555-0174",
    location: "Portland, OR",
    website: "voss.arch",
    since: "2026-06-02",
    status: "Active",
  },
  {
    id: "c3",
    name: "Marcus Reed",
    company: "Reed Fitness",
    email: "marcus@reedfitness.com",
    phone: "+1 (512) 555-0160",
    location: "Austin, TX",
    website: "reedfitness.com",
    since: "2026-10-01",
    status: "Active",
  },
  {
    id: "c4",
    name: "Hannah Cole",
    company: "Cole & Birch",
    email: "hannah@colebirch.com",
    phone: "+1 (646) 555-0129",
    location: "New York, NY",
    website: "colebirch.com",
    since: "2026-04-14",
    status: "Active",
  },
]

export const projects = [
  {
    id: "p1",
    clientId: "c1",
    name: "Brand website",
    status: "In progress",
    start: "2026-09-08",
    deadline: "2026-12-19",
    budget: 8400,
    progress: 68,
  },
  {
    id: "p2",
    clientId: "c2",
    name: "Architecture portfolio",
    status: "Review",
    start: "2026-06-02",
    deadline: "2026-11-28",
    budget: 6200,
    progress: 90,
  },
  {
    id: "p3",
    clientId: "c3",
    name: "Membership platform",
    status: "In progress",
    start: "2026-10-01",
    deadline: "2027-02-27",
    budget: 12800,
    progress: 44,
  },
  {
    id: "p4",
    clientId: "c4",
    name: "Editorial site",
    status: "Completed",
    start: "2026-04-14",
    deadline: "2026-09-30",
    budget: 5400,
    progress: 100,
  },
]

export const payments = [
  {
    id: "pay1",
    clientId: "c1",
    projectId: "p1",
    amount: 2800,
    date: "2026-10-01",
    status: "Paid",
    method: "Bank transfer",
  },
  {
    id: "pay2",
    clientId: "c1",
    projectId: "p1",
    amount: 2800,
    date: "2026-12-19",
    status: "Pending",
    method: "Card",
  },
  {
    id: "pay3",
    clientId: "c2",
    projectId: "p2",
    amount: 3100,
    date: "2026-08-01",
    status: "Paid",
    method: "Bank transfer",
  },
  {
    id: "pay4",
    clientId: "c2",
    projectId: "p2",
    amount: 3100,
    date: "2026-11-28",
    status: "Pending",
    method: "Bank transfer",
  },
  {
    id: "pay5",
    clientId: "c3",
    projectId: "p3",
    amount: 4200,
    date: "2026-10-15",
    status: "Paid",
    method: "Card",
  },
  {
    id: "pay6",
    clientId: "c3",
    projectId: "p3",
    amount: 1800,
    date: "2026-11-01",
    status: "Overdue",
    method: "Card",
  },
  {
    id: "pay7",
    clientId: "c4",
    projectId: "p4",
    amount: 5400,
    date: "2026-09-30",
    status: "Paid",
    method: "Bank transfer",
  },
]

export const leadsSeed = [
  {
    id: "l1",
    name: "Jordan Hale",
    company: "Hale & Co",
    email: "jordan@haleco.com",
    phone: "+1 (212) 555-0198",
    source: "Website",
    status: "New",
    notes: "Asked about a brand refresh and a new marketing site.",
    createdAt: "2026-11-24",
  },
  {
    id: "l2",
    name: "Maya Chen",
    company: "Northwind Studio",
    email: "maya@northwind.studio",
    phone: "+1 (415) 555-0142",
    source: "Referral",
    status: "Qualified",
    notes: "Referred by Sofia. Budget approved for a spring launch.",
    createdAt: "2026-11-18",
  },
  {
    id: "l3",
    name: "Priya Nair",
    company: "Lumen Health",
    email: "priya@lumenhealth.io",
    phone: "+1 (617) 555-0164",
    source: "LinkedIn",
    status: "Contacted",
    notes: "Wants a patient-portal prototype before committing.",
    createdAt: "2026-11-12",
  },
  {
    id: "l4",
    name: "Owen Brooks",
    company: "Brooks Legal",
    email: "owen@brookslegal.com",
    phone: "+1 (312) 555-0117",
    source: "Cold email",
    status: "Proposal",
    notes: "Proposal sent for a practice site and intake forms.",
    createdAt: "2026-11-05",
  },
  {
    id: "l5",
    name: "Sofia Alvarez",
    company: "Atelier Sofia",
    email: "sofia@ateliersofia.com",
    phone: "+1 (305) 555-0188",
    source: "Instagram",
    status: "Won",
    notes: "Signed. Work is tracked on the Brand website project.",
    createdAt: "2026-10-22",
  },
  {
    id: "l6",
    name: "Liam Park",
    company: "Park Logistics",
    email: "liam@parklogistics.com",
    phone: "+1 (206) 555-0133",
    source: "Referral",
    status: "Lost",
    notes: "Went with an in-house hire.",
    createdAt: "2026-10-09",
  },
]

export const activitySeed = [
  {
    id: "a0",
    title: "Kickoff call with Atelier Sofia",
    detail: "Brand website · deposit received",
    at: "2026-10-01T10:00:00",
    href: "/payments",
    clientId: "c1",
  },
  {
    id: "a1",
    title: "Proposal sent to Owen Brooks",
    detail: "Brooks Legal · practice site",
    at: "2026-11-27T09:15:00",
    href: "/leads",
    clientId: null,
  },
  {
    id: "a2",
    title: "Payment received from Cole & Birch",
    detail: "$5,400 · Editorial site",
    at: "2026-11-26T15:40:00",
    href: "/payments",
    clientId: "c4",
  },
  {
    id: "a3",
    title: "Jordan Hale submitted a website inquiry",
    detail: "Hale & Co · New lead",
    at: "2026-11-24T11:05:00",
    href: "/leads",
    clientId: null,
  },
  {
    id: "a4",
    title: "Invoice overdue for Reed Fitness",
    detail: "$1,800 · Membership platform",
    at: "2026-11-21T08:00:00",
    href: "/payments",
    clientId: "c3",
  },
  {
    id: "a5",
    title: "Voss Architecture moved to review",
    detail: "Architecture portfolio · 90% complete",
    at: "2026-11-20T16:20:00",
    href: "/projects",
    clientId: "c2",
  },
  {
    id: "a6",
    title: "Maya Chen marked as qualified",
    detail: "Northwind Studio · Referral",
    at: "2026-11-18T13:10:00",
    href: "/leads",
    clientId: null,
  },
]

export function clientById(id) {
  return clients.find((client) => client.id === id) || null
}

export function projectById(id) {
  return projects.find((project) => project.id === id) || null
}

export function projectsForClient(clientId) {
  return projects.filter((project) => project.clientId === clientId)
}

export function paymentsForClient(clientId) {
  return payments.filter((payment) => payment.clientId === clientId)
}

export function summarizePayments(items) {
  return items.reduce(
    (totals, payment) => {
      totals.total += payment.amount
      if (payment.status === "Paid") totals.paid += payment.amount
      else totals.pending += payment.amount
      if (payment.status === "Overdue") totals.overdue += payment.amount
      return totals
    },
    { total: 0, paid: 0, pending: 0, overdue: 0 },
  )
}

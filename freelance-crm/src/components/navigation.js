import {
  IconBell,
  IconClients,
  IconDashboard,
  IconDevelopers,
  IconEmployers,
  IconExpenses,
  IconInvoices,
  IconLeads,
  IconMessages,
  IconPayments,
  IconProfile,
  IconProjects,
  IconReports,
  IconSettings,
  IconTasks,
} from "./icons.jsx"

export const ADMIN_NAV = [
  {
    label: "Main",
    items: [
      { to: "/dashboard", label: "Dashboard", end: true, icon: IconDashboard },
      { to: "/clients", label: "Clients", icon: IconClients },
      { to: "/leads", label: "Leads", icon: IconLeads },
      { to: "/projects", label: "Projects", icon: IconProjects },
      { to: "/developers", label: "Developers / Employees", icon: IconDevelopers },
      { to: "/employers", label: "Employers", icon: IconEmployers },
      { to: "/tasks", label: "Tasks", icon: IconTasks },
    ],
  },
  {
    label: "Communication",
    items: [
      { to: "/messages", label: "Messages", icon: IconMessages },
      { to: "/notifications", label: "Notifications", icon: IconBell },
    ],
  },
  {
    label: "Finance",
    items: [
      { to: "/invoices", label: "Invoices", icon: IconInvoices },
      { to: "/payment-requests", label: "Payment requests", icon: IconPayments },
      { to: "/receipts", label: "Receipts", icon: IconPayments },
      { to: "/expenses", label: "Expenses", icon: IconExpenses },
      { to: "/payments", label: "Salary & Payments", icon: IconPayments },
    ],
  },
  {
    label: "Analytics",
    items: [{ to: "/reports", label: "Reports & Analytics", icon: IconReports }],
  },
  {
    label: "System",
    items: [
      { to: "/settings", label: "Settings", icon: IconSettings },
      { to: "/profile", label: "My Profile", icon: IconProfile },
    ],
  },
]

export const NAV_ITEMS = ADMIN_NAV[0].items

export const CLIENT_NAV = [
  {
    label: "Workspace",
    items: [
      { to: "/portal", label: "Overview", end: true, icon: IconDashboard },
      { to: "/portal/projects", label: "My Projects", icon: IconProjects },
      { to: "/portal/messages", label: "Messages", icon: IconMessages },
      { to: "/portal/documents", label: "Documents", icon: IconInvoices },
      { to: "/portal/invoices", label: "Invoices", icon: IconInvoices },
      { to: "/portal/payments", label: "Payments", icon: IconPayments },
      { to: "/portal/receipts", label: "Receipts", icon: IconPayments },
    ],
  },
  {
    label: "Account",
    items: [
      { to: "/portal/notifications", label: "Notifications", icon: IconBell },
      { to: "/portal/profile", label: "My Profile", icon: IconProfile },
      { to: "/settings", label: "Settings", icon: IconSettings },
    ],
  },
]

export function navForRole(role) {
  if (role === "developer") {
    return [
      { to: "/work", label: "My work", end: true, icon: IconDashboard },
      { to: "/work/messages", label: "Messages", icon: IconMessages },
      { to: "/work/tasks", label: "My tasks", icon: IconTasks },
      { to: "/work/salary", label: "Salary", icon: IconPayments },
      { to: "/work/notifications", label: "Notifications", icon: IconBell },
      { to: "/settings", label: "Settings", icon: IconSettings },
    ]
  }
  if (role === "client") {
    return CLIENT_NAV.flatMap((group) => group.items)
  }
  if (role === "employer") {
    return [
      { to: "/company", label: "Company", end: true, icon: IconDashboard },
      { to: "/company/messages", label: "Messages", icon: IconMessages },
      { to: "/company/notifications", label: "Notifications", icon: IconBell },
      { to: "/company/security", label: "Account security", icon: IconSettings },
    ]
  }
  return NAV_ITEMS
}

export function mobileNavForRole(role) {
  return navForRole(role).filter((item) => item.to !== "/settings")
}

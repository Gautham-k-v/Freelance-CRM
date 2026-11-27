import {
  IconClients,
  IconDashboard,
  IconLeads,
  IconPayments,
  IconProjects,
  IconSettings,
} from "./icons.jsx"

export const NAV_ITEMS = [
  { to: "/", label: "Dashboard", end: true, icon: IconDashboard },
  { to: "/leads", label: "Leads", icon: IconLeads },
  { to: "/clients", label: "Clients", icon: IconClients },
  { to: "/projects", label: "Projects", icon: IconProjects },
  { to: "/payments", label: "Payments", icon: IconPayments },
  { to: "/settings", label: "Settings", icon: IconSettings },
]

export const MOBILE_NAV_ITEMS = NAV_ITEMS.filter((item) => item.to !== "/settings")

function Icon({ className = "icon", children }) {
  return (
    <svg
      className={className}
      viewBox="0 0 24 24"
      fill="none"
      stroke="currentColor"
      strokeWidth="1.75"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
    >
      {children}
    </svg>
  )
}

export function IconDashboard() {
  return (
    <Icon>
      <rect x="3" y="3" width="7" height="9" rx="1.5" />
      <rect x="14" y="3" width="7" height="5" rx="1.5" />
      <rect x="14" y="12" width="7" height="9" rx="1.5" />
      <rect x="3" y="16" width="7" height="5" rx="1.5" />
    </Icon>
  )
}

export function IconLeads() {
  return (
    <Icon>
      <path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2" />
      <circle cx="9" cy="7" r="3" />
      <path d="M22 21v-2a4 4 0 0 0-3-3.87" />
      <path d="M16 3.13a3 3 0 0 1 0 5.75" />
    </Icon>
  )
}

export function IconClients() {
  return (
    <Icon>
      <rect x="3" y="7" width="18" height="13" rx="2" />
      <path d="M8 7V5a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2" />
    </Icon>
  )
}

export function IconProjects() {
  return (
    <Icon>
      <path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z" />
    </Icon>
  )
}

export function IconPayments() {
  return (
    <Icon>
      <rect x="2.5" y="5" width="19" height="14" rx="2" />
      <path d="M2.5 10h19" />
    </Icon>
  )
}

export function IconSettings() {
  return (
    <Icon>
      <circle cx="12" cy="12" r="3" />
      <path d="M12 2.5v2.2M12 19.3v2.2M4.9 4.9l1.6 1.6M17.5 17.5l1.6 1.6M2.5 12h2.2M19.3 12h2.2M4.9 19.1l1.6-1.6M17.5 6.5l1.6-1.6" />
    </Icon>
  )
}

export function IconSearch() {
  return (
    <Icon>
      <circle cx="11" cy="11" r="6.5" />
      <path d="m16 16 4 4" />
    </Icon>
  )
}

export function IconBell() {
  return (
    <Icon>
      <path d="M6 9a6 6 0 1 1 12 0c0 7 2 7 2 7H4s2 0 2-7" />
      <path d="M10 19a2 2 0 0 0 4 0" />
    </Icon>
  )
}

export function IconPlus() {
  return (
    <Icon>
      <path d="M12 5v14M5 12h14" />
    </Icon>
  )
}

export function IconX() {
  return (
    <Icon>
      <path d="M6 6l12 12M18 6 6 18" />
    </Icon>
  )
}

export function IconMail() {
  return (
    <Icon>
      <rect x="3" y="5" width="18" height="14" rx="2" />
      <path d="m4 7 8 6 8-6" />
    </Icon>
  )
}

export function IconTrash() {
  return (
    <Icon>
      <path d="M4 7h16" />
      <path d="M9 7V5h6v2" />
      <path d="M7 7l1 12h8l1-12" />
    </Icon>
  )
}

export function IconInbox() {
  return (
    <Icon className="icon icon-lg">
      <path d="M3 13h5l2 3h4l2-3h5" />
      <path d="M5 6h14l2 7v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-6Z" />
    </Icon>
  )
}

export function IconArrowLeft() {
  return (
    <Icon>
      <path d="M19 12H5" />
      <path d="m11 6-6 6 6 6" />
    </Icon>
  )
}

export function IconMenu() {
  return (
    <Icon>
      <path d="M4 7h16M4 12h16M4 17h16" />
    </Icon>
  )
}

export function IconDevelopers() {
  return (
    <Icon>
      <path d="M16 21v-2a4 4 0 0 0-4-4H7a4 4 0 0 0-4 4v2" />
      <circle cx="9.5" cy="7" r="3" />
      <path d="M19 8v6M16 11h6" />
    </Icon>
  )
}

export function IconEmployers() {
  return (
    <Icon>
      <path d="M4 20V6l8-3 8 3v14" />
      <path d="M9 20v-6h6v6" />
    </Icon>
  )
}

export function IconTasks() {
  return (
    <Icon>
      <rect x="4" y="4" width="16" height="16" rx="2" />
      <path d="m8 12 2.5 2.5L16 9" />
    </Icon>
  )
}

export function IconMessages() {
  return (
    <Icon>
      <path d="M5 17.5 3.5 21 8 19a8.5 8.5 0 1 0-3-1.5Z" />
    </Icon>
  )
}

export function IconInvoices() {
  return (
    <Icon>
      <path d="M7 3h8l4 4v14H7Z" />
      <path d="M15 3v4h4M9 12h6M9 16h6" />
    </Icon>
  )
}

export function IconExpenses() {
  return (
    <Icon>
      <path d="M4 7h16v12H4Z" />
      <path d="M8 7V5h8v2M12 11v4M10 13h4" />
    </Icon>
  )
}

export function IconReports() {
  return (
    <Icon>
      <path d="M4 19V5M4 19h16" />
      <path d="M8 15v-4M12 15V8M16 15v-6" />
    </Icon>
  )
}

export function IconProfile() {
  return (
    <Icon>
      <circle cx="12" cy="8" r="3" />
      <path d="M5 19a7 7 0 0 1 14 0" />
    </Icon>
  )
}

export function IconLogout() {
  return (
    <Icon>
      <path d="M10 7V5h9v14h-9v-2" />
      <path d="M13 12H4M7 9l-3 3 3 3" />
    </Icon>
  )
}

export function IconMic() {
  return (
    <Icon>
      <rect x="9" y="3" width="6" height="11" rx="3" />
      <path d="M6 11a6 6 0 0 0 12 0" />
      <path d="M12 17v4M9 21h6" />
    </Icon>
  )
}

export function IconMicOff() {
  return (
    <Icon>
      <path d="M9 9v2a3 3 0 0 0 5.1 2.1" />
      <path d="M15 9.3V6a3 3 0 0 0-5.1-2.1" />
      <path d="M6 11a6 6 0 0 0 9.3 5" />
      <path d="M18 11a6 6 0 0 1-.4 2.1" />
      <path d="M12 17v4M9 21h6M4 4l16 16" />
    </Icon>
  )
}

export function IconCamera() {
  return (
    <Icon>
      <rect x="3" y="7" width="13" height="10" rx="2" />
      <path d="m16 10 5-3v10l-5-3" />
    </Icon>
  )
}

export function IconCameraOff() {
  return (
    <Icon>
      <path d="M3 7h9l1 1" />
      <path d="M16 10.5 21 8v8l-3.2-1.9" />
      <path d="M3 7v10h11" />
      <path d="M4 4l16 16" />
    </Icon>
  )
}

export function IconScreenShare() {
  return (
    <Icon>
      <rect x="3" y="4" width="18" height="12" rx="2" />
      <path d="M8 20h8M12 16v4" />
      <path d="M12 8v5M9.5 10.5 12 8l2.5 2.5" />
    </Icon>
  )
}

export function IconHand() {
  return (
    <Icon>
      <path d="M8 11V6.5a1.5 1.5 0 0 1 3 0V11" />
      <path d="M11 10.5V5.5a1.5 1.5 0 0 1 3 0V11" />
      <path d="M14 10.5V7a1.5 1.5 0 0 1 3 0v6.5a5 5 0 0 1-5 5H11a5 5 0 0 1-5-5V12a1.5 1.5 0 0 1 3 0" />
    </Icon>
  )
}

export function IconUsers() {
  return (
    <Icon>
      <circle cx="9" cy="8" r="3" />
      <path d="M3.5 19a5.5 5.5 0 0 1 11 0" />
      <circle cx="17" cy="9" r="2.2" />
      <path d="M16 19a4.5 4.5 0 0 0 4.5-4.2" />
    </Icon>
  )
}

export function IconMore() {
  return (
    <Icon>
      <circle cx="6" cy="12" r="1.2" fill="currentColor" />
      <circle cx="12" cy="12" r="1.2" fill="currentColor" />
      <circle cx="18" cy="12" r="1.2" fill="currentColor" />
    </Icon>
  )
}

export function IconPhone() {
  return (
    <Icon>
      <path d="M7 3h3l1.5 4-2 1.5a12 12 0 0 0 6 6L17 13l4 1.5V18a2 2 0 0 1-2 2A16 16 0 0 1 5 6a2 2 0 0 1 2-3Z" />
    </Icon>
  )
}

export function IconPhoneOff() {
  return (
    <Icon>
      <path d="M7 3h3l1.5 4-2 1.5a12 12 0 0 0 6 6L17 13l4 1.5V18a2 2 0 0 1-2 2A16 16 0 0 1 5 6a2 2 0 0 1 2-3Z" />
      <path d="M4 4l16 16" />
    </Icon>
  )
}

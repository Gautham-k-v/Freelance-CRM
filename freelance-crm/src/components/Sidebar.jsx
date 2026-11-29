import { NavLink, useNavigate } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { homeForRole, roleLabel } from "../lib/roles.js"
import { initials } from "../utils/format.js"
import { IconLogout } from "./icons.jsx"
import { ADMIN_NAV, CLIENT_NAV, navForRole } from "./navigation.js"

export default function Sidebar({ open = false, onNavigate }) {
  const { profile: account, signOut } = useAuth()
  const navigate = useNavigate()
  const isAdmin = account?.role === "admin"
  const isClient = account?.role === "client"
  const isEmployer = account?.role === "employer"
  const groups = isAdmin ? ADMIN_NAV : isClient ? CLIENT_NAV : [{ label: "", items: navForRole(account?.role) }]
  const accountName = account?.full_name || account?.email || "Account"

  async function logout() {
    onNavigate?.()
    await signOut()
    navigate("/login", { replace: true })
  }

  return (
    <aside className={open ? "sidebar is-open" : "sidebar"}>
      <NavLink to={homeForRole(account?.role)} end className="brand" onClick={onNavigate}>
        <span className="brand-mark">F</span>
        <span className="brand-text">
          <strong>Freelance CRM</strong>
          <small>{roleLabel(account?.role)}</small>
        </span>
      </NavLink>
      <nav className="side-nav" aria-label="Primary">
        {groups.map((group) => (
          <div key={group.label || "nav"} className="nav-group">
            {group.label ? <p className="nav-label">{group.label}</p> : null}
            {group.items.map((item) => {
              const ItemIcon = item.icon
              return (
                <NavLink
                  key={item.to}
                  to={item.to}
                  end={item.end}
                  className={({ isActive }) => (isActive ? "nav-link is-active" : "nav-link")}
                  onClick={onNavigate}
                >
                  <ItemIcon />
                  <span>{item.label}</span>
                </NavLink>
              )
            })}
          </div>
        ))}
        {isAdmin || isClient || isEmployer ? (
          <button type="button" className="nav-link sign-out" onClick={logout}>
            <IconLogout />
            <span>Logout</span>
          </button>
        ) : null}
      </nav>
      <NavLink
        to={isAdmin ? "/profile" : isClient ? "/portal/profile" : isEmployer ? "/company" : "/settings"}
        className={({ isActive }) => (isActive ? "sidebar-user is-active" : "sidebar-user")}
        onClick={onNavigate}
      >
        <span className="avatar">{initials(accountName)}</span>
        <span className="sidebar-user-text">
          <strong>{accountName}</strong>
          <small>{roleLabel(account?.role)}</small>
        </span>
      </NavLink>
    </aside>
  )
}

import { NavLink } from "react-router-dom"
import { useCrm } from "../context/CrmContext.jsx"
import { initials } from "../utils/format.js"
import { NAV_ITEMS } from "./navigation.js"

export default function Sidebar({ onNavigate }) {
  const { profile } = useCrm()

  return (
    <aside className="sidebar">
      <NavLink to="/" end className="brand" onClick={onNavigate}>
        <span className="brand-mark">F</span>
        <span className="brand-text">
          <strong>Freelance CRM</strong>
          <small>{profile.business}</small>
        </span>
      </NavLink>
      <nav className="side-nav" aria-label="Primary">
        {NAV_ITEMS.map((item) => {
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
      </nav>
      <NavLink
        to="/settings"
        className={({ isActive }) => (isActive ? "sidebar-user is-active" : "sidebar-user")}
        onClick={onNavigate}
      >
        <span className="avatar">{initials(profile.name)}</span>
        <span className="sidebar-user-text">
          <strong>{profile.name}</strong>
          <small>{profile.email}</small>
        </span>
      </NavLink>
    </aside>
  )
}

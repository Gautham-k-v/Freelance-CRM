import { NavLink } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { mobileNavForRole } from "./navigation.js"

export default function MobileNav() {
  const { profile } = useAuth()
  const items = mobileNavForRole(profile?.role)

  return (
    <nav className="mobile-nav" aria-label="Mobile">
      {items.map((item) => {
        const ItemIcon = item.icon
        return (
          <NavLink
            key={item.to}
            to={item.to}
            end={item.end}
            className={({ isActive }) => (isActive ? "mobile-link is-active" : "mobile-link")}
          >
            <ItemIcon />
            <span>{item.label}</span>
          </NavLink>
        )
      })}
    </nav>
  )
}

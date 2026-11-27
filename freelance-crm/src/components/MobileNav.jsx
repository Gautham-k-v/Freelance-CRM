import { NavLink } from "react-router-dom"
import { MOBILE_NAV_ITEMS } from "./navigation.js"

export default function MobileNav() {
  return (
    <nav className="mobile-nav" aria-label="Mobile">
      {MOBILE_NAV_ITEMS.map((item) => {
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

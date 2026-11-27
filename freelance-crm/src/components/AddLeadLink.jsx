import { Link, useLocation } from "react-router-dom"
import { useMediaQuery } from "../hooks/useMediaQuery.js"
import { IconPlus } from "./icons.jsx"

export default function AddLeadLink({ children, className = "btn btn-primary" }) {
  const location = useLocation()
  const isDesktop = useMediaQuery("(min-width: 1024px)")

  return (
    <Link to="/leads/new" state={isDesktop ? { background: location } : undefined} className={className}>
      <IconPlus />
      {children}
    </Link>
  )
}

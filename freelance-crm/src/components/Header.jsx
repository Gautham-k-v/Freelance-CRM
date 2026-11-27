import { useEffect, useRef, useState } from "react"
import { Link, useLocation, useNavigate } from "react-router-dom"
import { useCrm } from "../context/CrmContext.jsx"
import { formatRelative, initials } from "../utils/format.js"
import { IconBell } from "./icons.jsx"
import SearchInput from "./SearchInput.jsx"

export default function Header() {
  const { profile, activity, leadQuery, setLeadQuery } = useCrm()
  const [open, setOpen] = useState(false)
  const panelRef = useRef(null)
  const navigate = useNavigate()
  const location = useLocation()

  useEffect(() => {
    if (!open) return undefined
    function onPointerDown(event) {
      if (!panelRef.current?.contains(event.target)) setOpen(false)
    }
    function onKeyDown(event) {
      if (event.key === "Escape") setOpen(false)
    }
    document.addEventListener("mousedown", onPointerDown)
    document.addEventListener("keydown", onKeyDown)
    return () => {
      document.removeEventListener("mousedown", onPointerDown)
      document.removeEventListener("keydown", onKeyDown)
    }
  }, [open])

  function onSearch(value) {
    setLeadQuery(value)
    if (value && !location.pathname.startsWith("/leads")) navigate("/leads")
  }

  return (
    <header className="topbar">
      <Link to="/" className="brand brand-mobile">
        <span className="brand-mark">F</span>
        <strong>Freelance CRM</strong>
      </Link>
      <div className="topbar-search">
        <SearchInput
          id="header-search"
          label="Search leads"
          value={leadQuery}
          onChange={onSearch}
          placeholder="Search leads"
        />
      </div>
      <div className="topbar-actions">
        <div className="notif" ref={panelRef}>
          <button
            type="button"
            className="icon-btn bell-wrap"
            aria-label="Recent activity"
            aria-expanded={open}
            onClick={() => setOpen((value) => !value)}
          >
            <IconBell />
            <span className="bell-dot" />
          </button>
          {open ? (
            <div className="notif-pop">
              <p className="notif-title">Recent activity</p>
              <ul>
                {activity.slice(0, 5).map((item) => (
                  <li key={item.id}>
                    <Link to={item.href} onClick={() => setOpen(false)}>
                      <strong>{item.title}</strong>
                      <span>
                        {item.detail} · {formatRelative(item.at)}
                      </span>
                    </Link>
                  </li>
                ))}
              </ul>
            </div>
          ) : null}
        </div>
        <Link to="/settings" className="user-chip" aria-label="Account settings">
          <span className="avatar">{initials(profile.name)}</span>
          <span className="user-meta">
            <strong>{profile.name}</strong>
            <small>Freelancer</small>
          </span>
        </Link>
      </div>
    </header>
  )
}

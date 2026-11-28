import { useEffect, useRef, useState } from "react"
import { Link, useNavigate } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { homeForRole, roleLabel } from "../lib/roles.js"
import { initials } from "../utils/format.js"
import { IconBell, IconMenu } from "./icons.jsx"
import SearchInput from "./SearchInput.jsx"

export default function Header({ onOpenNav }) {
  const { profile: account, signOut } = useAuth()
  const [menuOpen, setMenuOpen] = useState(false)
  const [search, setSearch] = useState("")
  const menuRef = useRef(null)
  const navigate = useNavigate()
  const accountName = account?.full_name || account?.email || "Account"
  const isAdmin = account?.role === "admin"
  const isClient = account?.role === "client"
  const usesDrawer = isAdmin || isClient

  useEffect(() => {
    if (!menuOpen) return undefined
    function onPointerDown(event) {
      if (!menuRef.current?.contains(event.target)) setMenuOpen(false)
    }
    function onKeyDown(event) {
      if (event.key === "Escape") setMenuOpen(false)
    }
    document.addEventListener("mousedown", onPointerDown)
    document.addEventListener("keydown", onKeyDown)
    return () => {
      document.removeEventListener("mousedown", onPointerDown)
      document.removeEventListener("keydown", onKeyDown)
    }
  }, [menuOpen])

  function onSearch(value) {
    setSearch(value)
    const query = value.trim()
    navigate(query ? `/clients?q=${encodeURIComponent(query)}` : "/clients")
  }

  return (
    <header className="topbar">
      {usesDrawer ? (
        <button type="button" className="icon-btn menu-btn" aria-label="Open menu" onClick={onOpenNav}>
          <IconMenu />
        </button>
      ) : null}
      <Link to={homeForRole(account?.role)} className="brand brand-mobile">
        <span className="brand-mark">F</span>
        <strong>Freelance CRM</strong>
      </Link>
      {isAdmin ? (
        <div className="topbar-search">
          <SearchInput
            id="header-search"
            label="Search clients"
            value={search}
            onChange={onSearch}
            placeholder="Search clients"
          />
        </div>
      ) : (
        <div className="topbar-search" />
      )}
      <div className="topbar-actions">
        {isAdmin || isClient ? (
          <Link to={isClient ? "/portal/notifications" : "/notifications"} className="icon-btn" aria-label="Notifications">
            <IconBell />
          </Link>
        ) : null}
        <div className="notif" ref={menuRef}>
          <button
            type="button"
            className="user-chip"
            aria-label="Account menu"
            aria-expanded={menuOpen}
            onClick={() => setMenuOpen((value) => !value)}
          >
            <span className="avatar">{initials(accountName)}</span>
            <span className="user-meta">
              <strong>{accountName}</strong>
              <small>{roleLabel(account?.role)}</small>
            </span>
          </button>
          {menuOpen ? (
            <div className="notif-pop account-menu">
              <p className="notif-title">{roleLabel(account?.role)}</p>
              <Link to="/settings" onClick={() => setMenuOpen(false)}>
                <strong>Account settings</strong>
              </Link>
              <button
                type="button"
                onClick={async () => {
                  setMenuOpen(false)
                  await signOut()
                  navigate("/login", { replace: true })
                }}
              >
                Sign out
              </button>
            </div>
          ) : null}
        </div>
      </div>
    </header>
  )
}

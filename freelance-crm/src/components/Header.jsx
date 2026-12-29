import { useEffect, useRef, useState } from "react"
import { Link, useLocation, useNavigate } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { fetchActivityUnreadCount, subscribeActivityRefresh } from "../lib/notificationsApi.js"
import { messagingUnreadTotal } from "../lib/messagingApi.js"
import { subscribeUnreadRefresh } from "../lib/portalData.js"
import { homeForRole, roleLabel } from "../lib/roles.js"
import { initials } from "../utils/format.js"
import { IconBell, IconMenu } from "./icons.jsx"
import SearchInput from "./SearchInput.jsx"

function messageLabel(unread) {
  if (!unread) return "Unread project messages could not be counted."
  if (unread.truncated && unread.count === 0) {
    return "No unread project messages in the latest 300 messages from other people. Older messages were not checked."
  }
  if (unread.truncated) {
    return `At least ${unread.count} unread project messages. Only the latest 300 messages from other people were checked.`
  }
  if (unread.count === 0) return "No unread project messages."
  return `${unread.count} unread project messages.`
}

function activityLabel(activity) {
  if (!activity) return "Activity alerts could not be counted."
  if (activity.count === 0) return "No unread activity alerts."
  return `${activity.count} unread activity alerts.`
}

function bellLabel(unread, activity) {
  return `Notifications. ${messageLabel(unread)} ${activityLabel(activity)}`
}

function bellText(unread) {
  if (!unread || unread.count < 1) return ""
  return unread.truncated ? `${unread.count}+` : String(unread.count)
}

export default function Header({ onOpenNav }) {
  const { profile: account, session, signOut } = useAuth()
  const [menuOpen, setMenuOpen] = useState(false)
  const [search, setSearch] = useState("")
  const [unread, setUnread] = useState(null)
  const [activity, setActivity] = useState(null)
  const menuRef = useRef(null)
  const navigate = useNavigate()
  const location = useLocation()
  const accountName = account?.full_name || account?.email || "Account"
  const isAdmin = account?.role === "admin"
  const isClient = account?.role === "client"
  const isDeveloper = account?.role === "developer"
  const isEmployer = account?.role === "employer"
  const usesDrawer = Boolean(account?.role)
  const showBell = isAdmin || isClient || isDeveloper || isEmployer
  const bellTo = isClient ? "/portal/notifications" : isDeveloper ? "/work/notifications" : isEmployer ? "/company/notifications" : "/notifications"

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

  useEffect(() => {
    if (!showBell) return undefined
    let active = true
    function load() {
      messagingUnreadTotal().then((result) => {
        if (!active) return
        if (!result.ok) {
          setUnread(null)
          return
        }
        setUnread({ count: result.count, truncated: false })
      })
    }
    function loadActivity() {
      fetchActivityUnreadCount().then((result) => {
        if (!active) return
        if (result.status !== "ready") {
          setActivity(null)
          return
        }
        setActivity({ count: result.count })
      })
    }
    load()
    loadActivity()
    const unsubscribe = subscribeUnreadRefresh(load)
    const unsubscribeActivity = subscribeActivityRefresh(loadActivity)
    return () => {
      active = false
      unsubscribe()
      unsubscribeActivity()
    }
  }, [showBell, session?.user?.id, location.pathname])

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
        {showBell ? (
          <>
            <Link to={bellTo} className="icon-btn bell-link" aria-label={bellLabel(unread, activity)}>
              <IconBell />
              {bellText(unread) ? <span className="bell-count">{bellText(unread)}</span> : null}
            </Link>
            {activity?.count > 0 ? (
              <Link to={bellTo} className="activity-chip">
                {activity.count} alerts
              </Link>
            ) : null}
          </>
        ) : null}
        <div className="notif" ref={menuRef}>
          <button
            type="button"
            className="user-chip"
            aria-expanded={menuOpen}
            onClick={() => setMenuOpen((value) => !value)}
          >
            <span className="avatar">{initials(accountName)}</span>
            <span className="user-meta">
              <strong>{accountName}</strong>
              <small>{roleLabel(account?.role)}</small>
            </span>
            <span className="sr-only">account menu</span>
          </button>
          {menuOpen ? (
            <div className="notif-pop account-menu">
              <p className="notif-title">{roleLabel(account?.role)}</p>
              {account?.role === "employer" ? (
                <Link to="/company/security" onClick={() => setMenuOpen(false)}>
                  <strong>Account security</strong>
                </Link>
              ) : (
                <Link to="/settings" onClick={() => setMenuOpen(false)}>
                  <strong>Account settings</strong>
                </Link>
              )}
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

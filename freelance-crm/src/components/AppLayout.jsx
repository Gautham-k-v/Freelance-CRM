import { useEffect, useState } from "react"
import { Outlet } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import Header from "./Header.jsx"
import MobileNav from "./MobileNav.jsx"
import Sidebar from "./Sidebar.jsx"

export default function AppLayout() {
  const { profile } = useAuth()
  const isAdmin = profile?.role === "admin"
  const isClient = profile?.role === "client"
  const usesDrawer = isAdmin || isClient
  const [navOpen, setNavOpen] = useState(false)

  useEffect(() => {
    if (!navOpen) return undefined
    function onKeyDown(event) {
      if (event.key === "Escape") setNavOpen(false)
    }
    document.addEventListener("keydown", onKeyDown)
    return () => document.removeEventListener("keydown", onKeyDown)
  }, [navOpen])

  return (
    <div className={usesDrawer ? "app-shell admin-shell" : "app-shell"}>
      <a className="skip" href="#main">
        Skip to content
      </a>
      {navOpen ? (
        <button type="button" className="nav-backdrop" aria-label="Close menu" onClick={() => setNavOpen(false)} />
      ) : null}
      <Sidebar open={navOpen} onNavigate={() => setNavOpen(false)} />
      <div className="main-col">
        <Header onOpenNav={() => setNavOpen(true)} />
        <main id="main" className="content">
          <Outlet />
        </main>
      </div>
      {usesDrawer ? null : <MobileNav />}
    </div>
  )
}

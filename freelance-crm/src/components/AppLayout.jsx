import { Outlet } from "react-router-dom"
import Header from "./Header.jsx"
import MobileNav from "./MobileNav.jsx"
import Sidebar from "./Sidebar.jsx"

export default function AppLayout() {
  return (
    <div className="app-shell">
      <a className="skip" href="#main">
        Skip to content
      </a>
      <Sidebar />
      <div className="main-col">
        <Header />
        <main id="main" className="content">
          <Outlet />
        </main>
      </div>
      <MobileNav />
    </div>
  )
}

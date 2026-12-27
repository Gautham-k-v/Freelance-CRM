import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { BrowserRouter, Route, Routes } from "react-router-dom"
import PublicProjectTrackPage from "./pages/PublicProjectTrackPage.jsx"
import { isPublicTrackingPath } from "./lib/publicTrackingPath.js"
import "./index.css"

function loadCrmFonts() {
  if (document.getElementById("crm-font-css")) return
  const preconnectGoogle = document.createElement("link")
  preconnectGoogle.rel = "preconnect"
  preconnectGoogle.href = "https://fonts.googleapis.com"
  const preconnectStatic = document.createElement("link")
  preconnectStatic.rel = "preconnect"
  preconnectStatic.href = "https://fonts.gstatic.com"
  preconnectStatic.crossOrigin = "anonymous"
  const stylesheet = document.createElement("link")
  stylesheet.id = "crm-font-css"
  stylesheet.rel = "stylesheet"
  stylesheet.href = "https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600;700&display=swap"
  document.head.append(preconnectGoogle, preconnectStatic, stylesheet)
}

const trackingEntry = isPublicTrackingPath(window.location.pathname, import.meta.env.BASE_URL)
const routerBasename = import.meta.env.BASE_URL.replace(/\/$/, "")
const root = createRoot(document.getElementById("root"))

if (trackingEntry) {
  root.render(
    <StrictMode>
      <BrowserRouter basename={routerBasename}>
        <Routes>
          <Route path="/track" element={<PublicProjectTrackPage />} />
        </Routes>
      </BrowserRouter>
    </StrictMode>,
  )
} else {
  loadCrmFonts()
  const [{ default: App }, { AuthProvider }, { checkSupabaseConnection }] = await Promise.all([
    import("./App.jsx"),
    import("./context/AuthContext.jsx"),
    import("./lib/supabase.js"),
  ])
  if (import.meta.env.DEV) {
    checkSupabaseConnection().then((result) => {
      const write = result.ok ? console.info : console.warn
      write(`[Supabase] ${result.message}`)
    })
  }
  root.render(
    <StrictMode>
      <BrowserRouter basename={routerBasename}>
        <AuthProvider>
          <App />
        </AuthProvider>
      </BrowserRouter>
    </StrictMode>,
  )
}

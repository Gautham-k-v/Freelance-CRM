import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { BrowserRouter, Route, Routes } from "react-router-dom"
import App from "./App.jsx"
import PublicProjectTrackPage from "./pages/PublicProjectTrackPage.jsx"
import { AuthProvider } from "./context/AuthContext.jsx"
import { isPublicTrackingPath } from "./lib/publicTrackingPath.js"
import { checkSupabaseConnection } from "./lib/supabase.js"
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

if (!trackingEntry) {
  loadCrmFonts()
  if (import.meta.env.DEV) {
    checkSupabaseConnection().then((result) => {
      const write = result.ok ? console.info : console.warn
      write(`[Supabase] ${result.message}`)
    })
  }
}

createRoot(document.getElementById("root")).render(
  <StrictMode>
    <BrowserRouter basename={routerBasename}>
      {trackingEntry ? (
        <Routes>
          <Route path="/track" element={<PublicProjectTrackPage />} />
        </Routes>
      ) : (
        <AuthProvider>
          <App />
        </AuthProvider>
      )}
    </BrowserRouter>
  </StrictMode>,
)

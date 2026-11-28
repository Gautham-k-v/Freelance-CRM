import { StrictMode } from "react"
import { createRoot } from "react-dom/client"
import { BrowserRouter } from "react-router-dom"
import App from "./App.jsx"
import { AuthProvider } from "./context/AuthContext.jsx"
import { checkSupabaseConnection } from "./lib/supabase.js"
import "./index.css"

if (import.meta.env.DEV) {
  checkSupabaseConnection().then((result) => {
    const write = result.ok ? console.info : console.warn
    write(`[Supabase] ${result.message}`)
  })
}

const routerBasename = import.meta.env.BASE_URL.replace(/\/$/, "")

createRoot(document.getElementById("root")).render(
  <StrictMode>
    <BrowserRouter basename={routerBasename}>
      <AuthProvider>
        <App />
      </AuthProvider>
    </BrowserRouter>
  </StrictMode>,
)

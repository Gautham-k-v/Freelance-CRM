import { Navigate, Route, Routes, useLocation } from "react-router-dom"
import AddLeadModal from "./components/AddLeadModal.jsx"
import AppLayout from "./components/AppLayout.jsx"
import AddLeadPage from "./pages/AddLeadPage.jsx"
import ClientProfilePage from "./pages/ClientProfilePage.jsx"
import ClientsPage from "./pages/ClientsPage.jsx"
import DashboardPage from "./pages/DashboardPage.jsx"
import LeadsPage from "./pages/LeadsPage.jsx"
import PaymentsPage from "./pages/PaymentsPage.jsx"
import ProjectsPage from "./pages/ProjectsPage.jsx"
import SettingsPage from "./pages/SettingsPage.jsx"

export default function App() {
  const location = useLocation()
  const background = location.state?.background

  return (
    <>
      <Routes location={background || location}>
        <Route element={<AppLayout />}>
          <Route index element={<DashboardPage />} />
          <Route path="leads" element={<LeadsPage />} />
          <Route path="leads/new" element={<AddLeadPage />} />
          <Route path="clients" element={<ClientsPage />} />
          <Route path="clients/:clientId" element={<ClientProfilePage />} />
          <Route path="projects" element={<ProjectsPage />} />
          <Route path="payments" element={<PaymentsPage />} />
          <Route path="settings" element={<SettingsPage />} />
          <Route path="*" element={<Navigate to="/" replace />} />
        </Route>
      </Routes>
      {background ? (
        <Routes>
          <Route path="leads/new" element={<AddLeadModal />} />
        </Routes>
      ) : null}
    </>
  )
}

import { Navigate, useParams } from "react-router-dom"
import { isLoginRole } from "../lib/roles.js"
import LoginPage from "./LoginPage.jsx"

export default function RoleLoginPage() {
  const { role } = useParams()
  if (!isLoginRole(role)) return <Navigate to="/login" replace />
  return <LoginPage expectedRole={role} />
}

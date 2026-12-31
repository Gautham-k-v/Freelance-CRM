import { Navigate, Route, Routes } from "react-router-dom"
import AppLayout from "./components/AppLayout.jsx"
import { ToastProvider } from "./context/ToastContext.jsx"
import { GuestOnly, RequireAuth, RequireRole } from "./components/RequireAuth.jsx"
import SalaryAdminPage from "./pages/SalaryAdminPage.jsx"
import ClientDetailPage from "./pages/ClientDetailPage.jsx"
import ClientsAdminPage from "./pages/ClientsAdminPage.jsx"
import EmployerDetailPage from "./pages/EmployerDetailPage.jsx"
import EmployerHomePage from "./pages/EmployerHomePage.jsx"
import EmployerNotificationsPage from "./pages/EmployerNotificationsPage.jsx"
import EmployerProjectPage from "./pages/EmployerProjectPage.jsx"
import EmployersAdminPage from "./pages/EmployersAdminPage.jsx"
import ExpensesAdminPage from "./pages/ExpensesAdminPage.jsx"
import LeadsAdminPage from "./pages/LeadsAdminPage.jsx"
import DashboardPage from "./pages/DashboardPage.jsx"
import DeveloperDetailPage from "./pages/DeveloperDetailPage.jsx"
import DeveloperNotificationsPage from "./pages/DeveloperNotificationsPage.jsx"
import DeveloperSalaryPage from "./pages/DeveloperSalaryPage.jsx"
import DeveloperTasksPage from "./pages/DeveloperTasksPage.jsx"
import DevelopersAdminPage from "./pages/DevelopersAdminPage.jsx"
import AcceptInvitePage from "./pages/AcceptInvitePage.jsx"
import ForgotPasswordPage from "./pages/ForgotPasswordPage.jsx"
import LoginChooserPage from "./pages/LoginChooserPage.jsx"
import RoleLoginPage from "./pages/RoleLoginPage.jsx"
import SignupPage from "./pages/SignupPage.jsx"
import VerifyEmailPage from "./pages/VerifyEmailPage.jsx"
import SetupPasswordPage from "./pages/SetupPasswordPage.jsx"
import ProfilePage from "./pages/ProfilePage.jsx"
import ReportsPage from "./pages/ReportsPage.jsx"
import ResetPasswordPage from "./pages/ResetPasswordPage.jsx"
import RoleHomePage from "./pages/RoleHomePage.jsx"
import SettingsPage from "./pages/SettingsPage.jsx"
import AccountSecurityPage from "./pages/AccountSecurityPage.jsx"
import MessagingPage from "./pages/MessagingPage.jsx"
import AdminNotificationsPage from "./pages/AdminNotificationsPage.jsx"
import InvoiceDetailPage from "./pages/InvoiceDetailPage.jsx"
import InvoiceEditPage from "./pages/InvoiceEditPage.jsx"
import InvoicePrintPage from "./pages/InvoicePrintPage.jsx"
import InvoicesAdminPage from "./pages/InvoicesAdminPage.jsx"
import PaymentRequestsAdminPage from "./pages/PaymentRequestsAdminPage.jsx"
import ReceiptsAdminPage from "./pages/ReceiptsAdminPage.jsx"
import AdminProjectPage from "./pages/AdminProjectPage.jsx"
import ProjectsAdminPage from "./pages/ProjectsAdminPage.jsx"
import TasksAdminPage from "./pages/TasksAdminPage.jsx"
import ClientDocumentsPage from "./pages/portal/ClientDocumentsPage.jsx"
import ClientInvoiceDetailPage from "./pages/portal/ClientInvoiceDetailPage.jsx"
import ClientInvoicePrintPage from "./pages/portal/ClientInvoicePrintPage.jsx"
import ClientInvoicesPage from "./pages/portal/ClientInvoicesPage.jsx"
import ClientPaymentRequestDetailPage from "./pages/portal/ClientPaymentRequestDetailPage.jsx"
import ClientPaymentRequestsPage from "./pages/portal/ClientPaymentRequestsPage.jsx"
import ClientReceiptsPage from "./pages/portal/ClientReceiptsPage.jsx"
import ClientNotificationsPage from "./pages/portal/ClientNotificationsPage.jsx"
import ClientOverviewPage from "./pages/portal/ClientOverviewPage.jsx"
import ClientProjectPage from "./pages/portal/ClientProjectPage.jsx"
import ClientProjectsPage from "./pages/portal/ClientProjectsPage.jsx"
import NotFoundPage from "./pages/NotFoundPage.jsx"
import PublicProjectTrackPage from "./pages/PublicProjectTrackPage.jsx"

export default function App() {
  return (
    <ToastProvider>
      <Routes>
        <Route
          path="/login"
          element={
            <GuestOnly>
              <LoginChooserPage />
            </GuestOnly>
          }
        />
        <Route
          path="/login/:role"
          element={
            <GuestOnly>
              <RoleLoginPage />
            </GuestOnly>
          }
        />
        <Route
          path="/forgot-password"
          element={
            <GuestOnly>
              <ForgotPasswordPage />
            </GuestOnly>
          }
        />
        <Route path="/reset-password" element={<ResetPasswordPage />} />
        <Route path="/accept-invite" element={<AcceptInvitePage />} />
        <Route path="/track" element={<PublicProjectTrackPage />} />
        <Route
          path="/signup/developer"
          element={
            <GuestOnly>
              <SignupPage role="developer" />
            </GuestOnly>
          }
        />
        <Route
          path="/signup/employer"
          element={
            <GuestOnly>
              <SignupPage role="employer" />
            </GuestOnly>
          }
        />
        <Route path="/signup/developer/verify" element={<VerifyEmailPage role="developer" />} />
        <Route path="/signup/employer/verify" element={<VerifyEmailPage role="employer" />} />
        <Route path="/signup/developer/password" element={<SetupPasswordPage role="developer" />} />
        <Route path="/signup/employer/password" element={<SetupPasswordPage role="employer" />} />
        <Route element={<RequireAuth />}>
          <Route
            path="invoices/:invoiceId/print"
            element={
              <RequireRole allow={["admin"]}>
                <InvoicePrintPage />
              </RequireRole>
            }
          />
          <Route
            path="portal/invoices/:invoiceId/print"
            element={
              <RequireRole allow={["client"]}>
                <ClientInvoicePrintPage />
              </RequireRole>
            }
          />
          <Route element={<AppLayout />}>
            <Route element={<RequireRole allow={["admin"]} />}>
              <Route index element={<Navigate to="/dashboard" replace />} />
              <Route path="dashboard" element={<DashboardPage />} />
              <Route path="clients" element={<ClientsAdminPage />} />
              <Route path="clients/:clientId" element={<ClientDetailPage />} />
              <Route path="leads" element={<LeadsAdminPage />} />
              <Route path="projects" element={<ProjectsAdminPage />} />
              <Route path="projects/:projectId" element={<AdminProjectPage />} />
              <Route path="developers" element={<DevelopersAdminPage />} />
              <Route path="developers/:developerId" element={<DeveloperDetailPage />} />
              <Route path="employers" element={<EmployersAdminPage />} />
              <Route path="employers/:employerId" element={<EmployerDetailPage />} />
              <Route path="tasks" element={<TasksAdminPage />} />
              <Route path="messages" element={<MessagingPage />} />
              <Route path="notifications" element={<AdminNotificationsPage />} />
              <Route path="invoices" element={<InvoicesAdminPage />} />
              <Route path="invoices/:invoiceId/edit" element={<InvoiceEditPage />} />
              <Route path="invoices/:invoiceId" element={<InvoiceDetailPage />} />
              <Route path="payment-requests" element={<PaymentRequestsAdminPage />} />
              <Route path="receipts" element={<ReceiptsAdminPage />} />
              <Route path="expenses" element={<ExpensesAdminPage />} />
              <Route path="payments" element={<SalaryAdminPage />} />
              <Route path="reports" element={<ReportsPage />} />
              <Route path="profile" element={<ProfilePage />} />
            </Route>
            <Route
              path="work"
              element={
                <RequireRole allow={["developer"]}>
                  <RoleHomePage />
                </RequireRole>
              }
            />
            <Route
              path="work/tasks"
              element={
                <RequireRole allow={["developer"]}>
                  <DeveloperTasksPage />
                </RequireRole>
              }
            />
            <Route
              path="work/salary"
              element={
                <RequireRole allow={["developer"]}>
                  <DeveloperSalaryPage />
                </RequireRole>
              }
            />
            <Route
              path="work/messages"
              element={
                <RequireRole allow={["developer"]}>
                  <MessagingPage eyebrow="My work" />
                </RequireRole>
              }
            />
            <Route
              path="work/notifications"
              element={
                <RequireRole allow={["developer"]}>
                  <DeveloperNotificationsPage />
                </RequireRole>
              }
            />
            <Route path="company" element={<RequireRole allow={["employer"]} />}>
              <Route index element={<EmployerHomePage />} />
              <Route path="messages" element={<MessagingPage eyebrow="Company" />} />
              <Route path="notifications" element={<EmployerNotificationsPage />} />
              <Route path="projects/:projectId" element={<EmployerProjectPage />} />
              <Route path="security" element={<AccountSecurityPage />} />
            </Route>
            <Route path="portal" element={<RequireRole allow={["client"]} />}>
              <Route index element={<ClientOverviewPage />} />
              <Route path="projects" element={<ClientProjectsPage />} />
              <Route path="projects/:projectId" element={<ClientProjectPage />} />
              <Route path="messages" element={<MessagingPage eyebrow="Workspace" />} />
              <Route path="documents" element={<ClientDocumentsPage />} />
              <Route path="invoices" element={<ClientInvoicesPage />} />
              <Route path="invoices/:invoiceId" element={<ClientInvoiceDetailPage />} />
              <Route path="payments" element={<ClientPaymentRequestsPage />} />
              <Route path="payments/:requestId" element={<ClientPaymentRequestDetailPage />} />
              <Route path="receipts" element={<ClientReceiptsPage />} />
              <Route path="notifications" element={<ClientNotificationsPage />} />
              <Route path="profile" element={<ProfilePage />} />
            </Route>
            <Route path="settings" element={<SettingsPage />} />
          </Route>
        </Route>
        <Route path="*" element={<NotFoundPage />} />
      </Routes>
    </ToastProvider>
  )
}

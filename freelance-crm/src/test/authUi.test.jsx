import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter, Route, Routes } from "react-router-dom"
import { describe, expect, it, vi } from "vitest"
import LoginPage from "../pages/LoginPage.jsx"
import LoginChooserPage from "../pages/LoginChooserPage.jsx"
import RoleLoginPage from "../pages/RoleLoginPage.jsx"
import ForgotPasswordPage from "../pages/ForgotPasswordPage.jsx"
import AcceptInvitePage from "../pages/AcceptInvitePage.jsx"
import ChangePasswordForm from "../components/ChangePasswordForm.jsx"
import { GuestOnly, RequireAuth, RequireRole } from "../components/RequireAuth.jsx"
import { AuthProvider, useAuth } from "../context/AuthContext.jsx"

vi.mock("../lib/supabase.js", () => ({
  supabase: null,
  getSupabaseConfigError: () => "Supabase is not configured.",
}))

vi.mock("../context/AuthContext.jsx", async () => {
  const actual = await vi.importActual("../context/AuthContext.jsx")
  return {
    ...actual,
    useAuth: vi.fn(),
  }
})

function renderLogin(overrides = {}) {
  useAuth.mockReturnValue({
    signIn: vi.fn(async () => ""),
    signInWithGoogle: vi.fn(async () => ""),
    signInWithGoogleIdToken: vi.fn(async () => ""),
    finishGoogleSession: vi.fn(async () => ""),
    session: null,
    ...overrides,
  })
  return render(
    <MemoryRouter>
      <LoginPage expectedRole="admin" />
    </MemoryRouter>,
  )
}

describe("mocked authentication UI", () => {
  it("rejects empty login fields before calling sign-in", async () => {
    const user = userEvent.setup()
    const signIn = vi.fn(async () => "")
    renderLogin({ signIn })
    await user.click(screen.getByRole("button", { name: "Sign in" }))
    expect(await screen.findByText("Email is required.")).toBeInTheDocument()
    expect(signIn).not.toHaveBeenCalled()
  })

  it("submits a valid login with remember-me enabled by default", async () => {
    const user = userEvent.setup()
    const signIn = vi.fn(async () => "")
    renderLogin({ signIn })
    await user.type(screen.getByLabelText(/email/i), "person@example.com")
    await user.type(screen.getByLabelText(/^password/i), "password1")
    await user.click(screen.getByRole("button", { name: "Sign in" }))
    expect(signIn).toHaveBeenCalledWith({
      email: "person@example.com",
      password: "password1",
      remember: true,
      expectedRole: "admin",
    })
  })

  it("passes remember-me disabled when the checkbox is cleared", async () => {
    const user = userEvent.setup()
    const signIn = vi.fn(async () => "")
    renderLogin({ signIn })
    await user.type(screen.getByLabelText(/email/i), "person@example.com")
    await user.type(screen.getByLabelText(/^password/i), "password1")
    await user.click(screen.getByLabelText("Remember me"))
    await user.click(screen.getByRole("button", { name: "Sign in" }))
    expect(signIn).toHaveBeenCalledWith({
      email: "person@example.com",
      password: "password1",
      remember: false,
      expectedRole: "admin",
    })
  })

  it("shows a generic invalid-credentials message", async () => {
    const user = userEvent.setup()
    renderLogin({ signIn: vi.fn(async () => "Email or password is incorrect.") })
    await user.type(screen.getByLabelText(/email/i), "person@example.com")
    await user.type(screen.getByLabelText(/^password/i), "password1")
    await user.click(screen.getByRole("button", { name: "Sign in" }))
    expect(await screen.findByText("Email or password is incorrect.")).toBeInTheDocument()
  })

  it("sends forgot-password from a dedicated page with that role", () => {
    renderLogin()
    const links = screen.getAllByRole("link", { name: /forgot password/i })
    expect(links.length).toBeGreaterThan(0)
    for (const link of links) {
      expect(link).toHaveAttribute("href", "/forgot-password?role=admin")
    }
  })

  it("returns recovery to the matching role sign-in page", () => {
    sessionStorage.clear()
    useAuth.mockReturnValue({ requestPasswordReset: vi.fn(async () => "") })
    render(
      <MemoryRouter initialEntries={["/forgot-password?role=developer"]}>
        <ForgotPasswordPage />
      </MemoryRouter>,
    )
    expect(screen.getByRole("link", { name: /back to sign in/i })).toHaveAttribute("href", "/login/developer")
    expect(sessionStorage.getItem("crm-recovery-role")).toBe("developer")
  })

  it("ignores an unsafe recovery role and returns to the chooser", () => {
    sessionStorage.clear()
    useAuth.mockReturnValue({ requestPasswordReset: vi.fn(async () => "") })
    render(
      <MemoryRouter initialEntries={["/forgot-password?role=https://evil.example"]}>
        <ForgotPasswordPage />
      </MemoryRouter>,
    )
    expect(screen.getByRole("link", { name: /back to sign in/i })).toHaveAttribute("href", "/login")
    expect(sessionStorage.getItem("crm-recovery-role")).toBeNull()
  })

  it("shows the password-updated message on the chooser", () => {
    render(
      <MemoryRouter initialEntries={[{ pathname: "/login", state: { reset: true } }]}>
        <LoginChooserPage />
      </MemoryRouter>,
    )
    expect(screen.getByText("Password updated. Sign in with the new password.")).toBeInTheDocument()
  })

  it("shows a dedicated sign-in page for each role", () => {
    useAuth.mockReturnValue({
      signIn: vi.fn(async () => ""),
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
    })
    render(
      <MemoryRouter>
        <LoginChooserPage />
      </MemoryRouter>,
    )
    expect(screen.getByRole("link", { name: /admin sign in/i })).toHaveAttribute("href", "/login/admin")
    expect(screen.getByRole("link", { name: /developer sign in/i })).toHaveAttribute("href", "/login/developer")
    expect(screen.getByRole("link", { name: /client sign in/i })).toHaveAttribute("href", "/login/client")
    expect(screen.getByRole("link", { name: /employer sign in/i })).toHaveAttribute("href", "/login/employer")
  })

  it("rejects a role mismatch on a dedicated sign-in page", async () => {
    const user = userEvent.setup()
    const signIn = vi.fn(async () => "This account cannot use the Admin sign-in page. Choose the sign-in page for this account.")
    useAuth.mockReturnValue({
      signIn,
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
    })
    render(
      <MemoryRouter initialEntries={["/login/admin"]}>
        <Routes>
          <Route path="/login/:role" element={<RoleLoginPage />} />
        </Routes>
      </MemoryRouter>,
    )
    await user.type(screen.getByLabelText(/email/i), "person@example.com")
    await user.type(screen.getByLabelText(/^password/i), "password1")
    await user.click(screen.getByRole("button", { name: "Sign in" }))
    expect(signIn).toHaveBeenCalledWith({
      email: "person@example.com",
      password: "password1",
      remember: true,
      expectedRole: "admin",
    })
    expect(await screen.findByText(/cannot use the Admin sign-in page/i)).toBeInTheDocument()
  })

  it("requires the current password, length, and matching confirmation", async () => {
    const user = userEvent.setup()
    const changePassword = vi.fn(async () => "")
    useAuth.mockReturnValue({ changePassword })
    render(<ChangePasswordForm />)

    await user.click(screen.getByRole("button", { name: "Change password" }))
    expect(await screen.findByText("Current password is required.")).toBeInTheDocument()

    await user.type(screen.getByLabelText("Current password"), "old-password")
    await user.type(screen.getByLabelText("New password"), "short")
    await user.click(screen.getByRole("button", { name: "Change password" }))
    expect(await screen.findByText("Password must be at least 8 characters.")).toBeInTheDocument()

    await user.clear(screen.getByLabelText("New password"))
    await user.type(screen.getByLabelText("New password"), "new-password")
    await user.type(screen.getByLabelText("Confirm new password"), "other-password")
    await user.click(screen.getByRole("button", { name: "Change password" }))
    expect(await screen.findByText("The passwords do not match.")).toBeInTheDocument()
    expect(changePassword).not.toHaveBeenCalled()
  })

  it("prevents duplicate password-change submission while saving", async () => {
    const user = userEvent.setup()
    let resolveChange
    const changePassword = vi.fn(
      () =>
        new Promise((resolve) => {
          resolveChange = resolve
        }),
    )
    useAuth.mockReturnValue({ changePassword })
    render(<ChangePasswordForm />)
    await user.type(screen.getByLabelText("Current password"), "old-password")
    await user.type(screen.getByLabelText("New password"), "new-password")
    await user.type(screen.getByLabelText("Confirm new password"), "new-password")
    await user.click(screen.getByRole("button", { name: "Change password" }))
    expect(screen.getByRole("button", { name: "Saving…" })).toBeDisabled()
    await user.click(screen.getByRole("button", { name: "Saving…" }))
    expect(changePassword).toHaveBeenCalledTimes(1)
    resolveChange("")
    expect(await screen.findByText("Password updated. Other signed-in sessions were closed.")).toBeInTheDocument()
  })

  it("rejects an empty recovery email before requesting a reset", async () => {
    sessionStorage.clear()
    const user = userEvent.setup()
    const requestPasswordReset = vi.fn(async () => "")
    useAuth.mockReturnValue({ requestPasswordReset })
    render(
      <MemoryRouter>
        <ForgotPasswordPage />
      </MemoryRouter>,
    )
    await user.click(screen.getByRole("button", { name: "Send reset link" }))
    expect(await screen.findByText("Email is required.")).toBeInTheDocument()
    expect(requestPasswordReset).not.toHaveBeenCalled()
  })

  it("asks for the invitation email when no invite session exists", () => {
    useAuth.mockReturnValue({
      ready: true,
      session: null,
      profile: null,
      profileIssue: "",
      updatePassword: vi.fn(),
      refreshProfile: vi.fn(),
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <AcceptInvitePage />
      </MemoryRouter>,
    )
    expect(screen.getByText("Open your invitation")).toBeInTheDocument()
  })

  it("enforces invitation password length before activation", async () => {
    const user = userEvent.setup()
    const updatePassword = vi.fn(async () => "")
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: { role: "client", status: "pending_approval" },
      profileIssue: "",
      updatePassword,
      refreshProfile: vi.fn(),
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <AcceptInvitePage />
      </MemoryRouter>,
    )
    await user.type(screen.getByLabelText(/^password/i), "short")
    await user.type(screen.getByLabelText(/confirm password/i), "short")
    await user.click(screen.getByRole("button", { name: "Save password" }))
    expect(await screen.findByText("Password must be at least 8 characters.")).toBeInTheDocument()
    expect(updatePassword).not.toHaveBeenCalled()
  })
})

describe("mocked route guards", () => {
  it("sends signed-out visitors to login", () => {
    useAuth.mockReturnValue({ ready: true, session: null, profile: null, profileIssue: "" })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.queryByText("Checking your session")).not.toBeInTheDocument()
  })

  it("holds inactive accounts", () => {
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: { role: "client", status: "inactive" },
      profileIssue: "",
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.getByText("Account inactive")).toBeInTheDocument()
  })

  it("holds rejected accounts", () => {
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: { role: "developer", status: "rejected" },
      profileIssue: "",
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.getByText("Account not approved")).toBeInTheDocument()
  })

  it("holds pending invitation setup", () => {
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: { role: "client", status: "pending_approval" },
      profileIssue: "",
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.getByText("Finish account setup")).toBeInTheDocument()
  })

  it("shows missing-profile handling", () => {
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: null,
      profileIssue: "",
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.getByText("No role assigned")).toBeInTheDocument()
  })

  it("shows profile-loading failure", () => {
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: null,
      profileIssue: "Your profile could not be loaded. Run the authentication SQL, then try again.",
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.getByText("Account setup needed")).toBeInTheDocument()
  })

  it("redirects a client away from an admin-only route", () => {
    useAuth.mockReturnValue({ profile: { role: "client" } })
    render(
      <MemoryRouter initialEntries={["/dashboard"]}>
        <RequireRole allow={["admin"]}>
          <p>Admin only</p>
        </RequireRole>
      </MemoryRouter>,
    )
    expect(screen.queryByText("Admin only")).not.toBeInTheDocument()
  })

  it("keeps the sign-in form mounted while a password check has no session yet", () => {
    useAuth.mockReturnValue({
      ready: true,
      signingIn: true,
      session: null,
      profile: null,
      profileIssue: "",
    })
    render(
      <MemoryRouter>
        <GuestOnly>
          <p>Admin sign in</p>
        </GuestOnly>
      </MemoryRouter>,
    )
    expect(screen.getByText("Admin sign in")).toBeInTheDocument()
    expect(screen.queryByText("Checking your session")).not.toBeInTheDocument()
  })

  it("hides the sign-in form while a signed-in role check is still running", () => {
    useAuth.mockReturnValue({
      ready: true,
      signingIn: true,
      session: { user: { id: "1" } },
      profile: { role: "admin", status: "active" },
      profileIssue: "",
    })
    render(
      <MemoryRouter>
        <GuestOnly>
          <p>Admin sign in</p>
        </GuestOnly>
      </MemoryRouter>,
    )
    expect(screen.getByText("Checking your session")).toBeInTheDocument()
    expect(screen.getByText("Admin sign in")).not.toBeVisible()
  })

  it("redirects an employer away from a developer route", () => {
    useAuth.mockReturnValue({ profile: { role: "employer" } })
    render(
      <MemoryRouter initialEntries={["/work"]}>
        <RequireRole allow={["developer"]}>
          <p>Developer only</p>
        </RequireRole>
      </MemoryRouter>,
    )
    expect(screen.queryByText("Developer only")).not.toBeInTheDocument()
  })
})

describe("provider wiring", () => {
  it("keeps AuthProvider available for integration tests", () => {
    expect(AuthProvider).toBeTypeOf("function")
  })
})

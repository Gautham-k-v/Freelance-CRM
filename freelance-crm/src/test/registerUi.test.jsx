import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { beforeEach, describe, expect, it, vi } from "vitest"
import SignupPage from "../pages/SignupPage.jsx"
import VerifyEmailPage from "../pages/VerifyEmailPage.jsx"
import LoginPage from "../pages/LoginPage.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { rememberSignupChallenge } from "../lib/registerApi.js"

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

vi.mock("../lib/registerApi.js", async () => {
  const actual = await vi.importActual("../lib/registerApi.js")
  return {
    ...actual,
    registerPublicAccount: vi.fn(async () => ({ needsVerification: true, emailMasked: "d***@localhost.test" })),
    verifyRegistrationOtp: vi.fn(async () => ({ error: "This verification code is invalid or has expired." })),
    resendRegistrationOtp: vi.fn(async () => ({ error: "Wait before requesting another verification code.", cooldownSeconds: 24 })),
    registrationCooldown: vi.fn(async () => ({ cooldownSeconds: 18 })),
  }
})

describe("registration UI", () => {
  beforeEach(() => {
    useAuth.mockReturnValue({
      signIn: vi.fn(async () => ""),
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
      refreshProfile: vi.fn(),
      profile: null,
    })
  })

  it("rejects empty developer registration fields", async () => {
    const user = userEvent.setup()
    render(
      <MemoryRouter>
        <SignupPage role="developer" />
      </MemoryRouter>,
    )
    await user.click(screen.getByRole("button", { name: "Create account" }))
    expect(await screen.findByText("Name is required.")).toBeInTheDocument()
    expect(screen.getByText("Email is required.")).toBeInTheDocument()
  })

  it("does not ask for a password before email verification", () => {
    render(
      <MemoryRouter>
        <SignupPage role="employer" />
      </MemoryRouter>,
    )
    expect(screen.getByLabelText(/full name/i)).toBeInTheDocument()
    expect(screen.getByLabelText(/^email/i)).toBeInTheDocument()
    expect(screen.queryByLabelText(/^password/i)).not.toBeInTheDocument()
  })

  it("shows signup only on developer and employer login pages", () => {
    useAuth.mockReturnValue({ signIn: vi.fn(async () => "") })
    const { rerender } = render(
      <MemoryRouter>
        <LoginPage expectedRole="developer" />
      </MemoryRouter>,
    )
    expect(screen.getByRole("link", { name: /create a developer account/i })).toHaveAttribute("href", "/signup/developer")
    rerender(
      <MemoryRouter>
        <LoginPage expectedRole="admin" />
      </MemoryRouter>,
    )
    expect(screen.queryByRole("link", { name: /create a/i })).not.toBeInTheDocument()
    rerender(
      <MemoryRouter>
        <LoginPage expectedRole="client" />
      </MemoryRouter>,
    )
    expect(screen.queryByRole("link", { name: /create a/i })).not.toBeInTheDocument()
  })

  it("shows the server cooldown on the verification page", async () => {
    useAuth.mockReturnValue({ refreshProfile: vi.fn(), profile: null })
    rememberSignupChallenge({ email: "dev@localhost.test", role: "developer", emailMasked: "d***@localhost.test" })
    render(
      <MemoryRouter>
        <VerifyEmailPage role="developer" />
      </MemoryRouter>,
    )
    expect(await screen.findByRole("button", { name: /resend code in 18s/i })).toBeDisabled()
    expect(screen.getByLabelText(/verification code/i)).toBeInTheDocument()
  })
})

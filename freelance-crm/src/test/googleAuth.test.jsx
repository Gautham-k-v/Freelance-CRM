import { render, screen } from "@testing-library/react"
import { MemoryRouter } from "react-router-dom"
import { beforeEach, describe, expect, it, vi } from "vitest"
import LoginPage from "../pages/LoginPage.jsx"
import SignupPage from "../pages/SignupPage.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { rememberGoogleReturnError } from "../lib/googleAuth.js"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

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

const root = resolve(import.meta.dirname, "../..")

function read(relativePath) {
  return readFileSync(resolve(root, relativePath), "utf8")
}

describe("Google authentication UI and contracts", () => {
  beforeEach(() => {
    sessionStorage.clear()
  })

  it("shows Continue with Google on a role login page", () => {
    useAuth.mockReturnValue({
      signIn: vi.fn(async () => ""),
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      registerWithGoogleCredential: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
      ready: true,
      signingIn: false,
    })
    render(
      <MemoryRouter>
        <LoginPage expectedRole="developer" />
      </MemoryRouter>,
    )
    expect(screen.getByRole("button", { name: "Continue with Google" })).toBeInTheDocument()
    expect(screen.getByRole("button", { name: "Sign in" })).toBeInTheDocument()
  })

  it("shows Google registration on developer signup and keeps password fields off the form", () => {
    useAuth.mockReturnValue({
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      registerWithGoogleCredential: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
      ready: true,
      signingIn: false,
    })
    render(
      <MemoryRouter>
        <SignupPage role="developer" />
      </MemoryRouter>,
    )
    expect(screen.getByRole("button", { name: "Continue with Google" })).toBeInTheDocument()
    expect(screen.queryByLabelText(/^password/i)).not.toBeInTheDocument()
  })

  it("keeps the employer Google button from submitting the registration form", () => {
    useAuth.mockReturnValue({
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      registerWithGoogleCredential: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
      ready: true,
      signingIn: false,
    })
    render(
      <MemoryRouter>
        <SignupPage role="employer" />
      </MemoryRouter>,
    )
    const googleButton = screen.getByRole("button", { name: "Continue with Google" })
    expect(googleButton).toHaveAttribute("type", "button")
    expect(googleButton.closest("form")).toBeNull()
  })

  it("shows a Google registration refusal after the callback finishes", () => {
    useAuth.mockReturnValue({
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      registerWithGoogleCredential: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: { user: { id: "pending-google" } },
      ready: true,
      signingIn: true,
      googleReturnError: "",
    })
    const view = render(
      <MemoryRouter>
        <SignupPage role="employer" />
      </MemoryRouter>,
    )
    rememberGoogleReturnError("This account cannot be claimed through public Google registration.")
    useAuth.mockReturnValue({
      signInWithGoogle: vi.fn(async () => ""),
      signInWithGoogleIdToken: vi.fn(async () => ""),
      registerWithGoogleCredential: vi.fn(async () => ""),
      finishGoogleSession: vi.fn(async () => ""),
      session: null,
      ready: true,
      signingIn: false,
      googleReturnError: "This account cannot be claimed through public Google registration.",
    })
    view.rerender(
      <MemoryRouter>
        <SignupPage role="employer" />
      </MemoryRouter>,
    )
    expect(screen.getByRole("alert")).toHaveTextContent("This account cannot be claimed through public Google registration.")
  })

  it("keeps nonce verification and trusted Google registration on the server", () => {
    expect(read("supabase/config.toml")).toContain("[auth.external.google]")
    expect(read("supabase/config.toml")).toContain('secret = "env(SUPABASE_AUTH_EXTERNAL_GOOGLE_SECRET)"')
    expect(read("supabase/config.toml")).not.toMatch(/GOCSPX|apps.googleusercontent.com/)
    expect(read("src/lib/googleAuth.js")).toContain("createGoogleNonce")
    expect(read("src/lib/googleAuth.js")).toContain("consumeGoogleReturnError")
    expect(read("src/context/AuthContext.jsx")).toContain("rememberGoogleReturnError")
    expect(read("src/components/GoogleAuthPanel.jsx")).toContain("auto_select: false")
    expect(read("src/components/GoogleAuthPanel.jsx")).toContain("use_fedcm_for_prompt: true")
    expect(read("src/components/GoogleAuthPanel.jsx")).toContain("googleReturnError")
    expect(read("src/components/GoogleAuthPanel.jsx")).toContain("googlePromptAlreadyShown")
    expect(read("src/context/AuthContext.jsx")).toContain("clearGooglePromptShown")
    expect(read("src/context/AuthContext.jsx")).toContain("abandonGoogleSession")
    expect(read("src/context/AuthContext.jsx")).toContain("setGoogleReturnError(message)")
    expect(read("src/context/AuthContext.jsx")).toContain('queryParams: { prompt: "select_account" }')
    expect(read("supabase/functions/register-account/index.ts")).toContain("start_google_registration")
    expect(read("supabase/functions/register-account/index.ts")).toContain("complete_google_registration")
    expect(read("supabase/functions/register-account/index.ts")).toContain("provision_google_registration")
    expect(read("supabase/local/auth_phase10_google.sql")).toContain("Google account creation requires a trusted registration request.")
    expect(read("src/lib/googleAuth.js")).toContain("requestGoogleAuthCode")
    expect(read("supabase/functions/register-account/index.ts")).toContain('PUBLIC_ROLES = new Set(["developer", "employer"])')
    expect(read("supabase/local/auth_phase10_google.sql")).toContain("profile_google_credential_is_ready")
    expect(read("supabase/local/auth_phase10_google.sql")).toContain("session_user")
    expect(read("supabase/local/auth_phase10_google.sql")).toContain("hook_guard_auth_user_created")
    expect(read("supabase/config.toml")).toContain("[auth.hook.before_user_created]")
    expect(read("supabase/functions/register-account/index.ts")).toContain("identity?.identity_data?.email_verified === true")
    expect(read("supabase/functions/register-account/index.ts")).not.toContain("user?.email_confirmed_at")
    expect(read("src/lib/supabase.js")).toContain('flowType: "pkce"')
    expect(read("src/lib/googleAuth.js")).toContain("crm-google-intent-secret")
    expect(read("src/context/AuthContext.jsx")).toContain("intentSecret")
    expect(read("src/App.jsx")).not.toContain('path="/signup/admin"')
    expect(read("src/App.jsx")).not.toContain('path="/signup/client"')
  })
})

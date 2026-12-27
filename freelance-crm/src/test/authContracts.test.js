import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { describe, expect, it } from "vitest"
import { forgotPasswordPath, homeForRole, loginPathForRole } from "../lib/roles.js"
import { accountHoldForProfile } from "../lib/accountStatus.js"

const root = resolve(import.meta.dirname, "../..")

function read(relativePath) {
  return readFileSync(resolve(root, relativePath), "utf8")
}

describe("authentication source contracts", () => {
  it("maps each role to its existing home", () => {
    expect(homeForRole("admin")).toBe("/dashboard")
    expect(homeForRole("developer")).toBe("/work")
    expect(homeForRole("client")).toBe("/portal")
    expect(homeForRole("employer")).toBe("/company")
    expect(loginPathForRole("admin")).toBe("/login/admin")
    expect(loginPathForRole("developer")).toBe("/login/developer")
    expect(loginPathForRole("client")).toBe("/login/client")
    expect(loginPathForRole("employer")).toBe("/login/employer")
    expect(loginPathForRole("https://evil.example")).toBe("/login")
    expect(forgotPasswordPath("admin")).toBe("/forgot-password?role=admin")
    expect(forgotPasswordPath("https://evil.example")).toBe("/forgot-password")
  })

  it("keeps account-status hold copy", () => {
    expect(accountHoldForProfile({ status: "pending_approval", role: "client" }).title).toBe("Finish account setup")
    expect(accountHoldForProfile({ status: "pending_approval", role: "developer", account_origin: "public" }).title).toBe("Waiting for approval")
    expect(accountHoldForProfile({ status: "inactive" }).title).toBe("Account inactive")
    expect(accountHoldForProfile({ status: "rejected" }).title).toBe("Account not approved")
    expect(accountHoldForProfile({ status: "pending_verification" }).title).toMatch(/verif/i)
    expect(accountHoldForProfile({ status: "pending_verification", role: "developer", account_origin: "public" }).setupPath).toBe("/signup/developer/password")
  })

  it("does not put a service-role key in frontend source", () => {
    const files = [
      "src/lib/supabase.js",
      "src/context/AuthContext.jsx",
      "src/components/ChangePasswordForm.jsx",
      "src/pages/AccountSecurityPage.jsx",
      "src/pages/SettingsPage.jsx",
      "src/pages/LoginPage.jsx",
      "src/pages/LoginChooserPage.jsx",
      "src/pages/RoleLoginPage.jsx",
    ]
    for (const file of files) {
      expect(read(file)).not.toMatch(/SERVICE_ROLE|service_role/)
    }
  })

  it("requires current-password verification for signed-in password change", () => {
    const source = read("src/context/AuthContext.jsx")
    expect(source).toContain("signInWithPassword")
    expect(source).toContain("changePassword")
    expect(source).toContain('scope: "others"')
    expect(source).toContain("This account cannot change its password until it is active.")
  })

  it("keeps remember-me storage and session restoration settings", () => {
    const auth = read("src/context/AuthContext.jsx")
    const client = read("src/lib/supabase.js")
    expect(auth).toContain('localStorage.setItem("crm-auth-remember"')
    expect(client).toContain("persistSession: true")
    expect(client).toContain("autoRefreshToken: true")
    expect(client).toContain('flowType: "pkce"')
    expect(client).toContain("detectSessionInUrl: shouldDetectImplicitCallback")
    expect(client).toContain("return false")
    expect(client).toContain('localStorage.getItem("crm-auth-remember") === "0" ? sessionStorage : localStorage')
  })

  it("keeps password recovery and invitation activation on the existing Auth client", () => {
    expect(read("src/pages/ForgotPasswordPage.jsx")).toContain("requestPasswordReset")
    expect(read("src/pages/ForgotPasswordPage.jsx")).toContain("loginPathForRole")
    expect(read("src/pages/LoginPage.jsx")).toContain("forgotPasswordPath")
    expect(read("src/pages/ResetPasswordPage.jsx")).toContain("loginPathForRole")
    expect(read("src/pages/ResetPasswordPage.jsx")).toContain("verifyOtp")
    expect(read("src/pages/ResetPasswordPage.jsx")).toContain("This reset link has expired. Request a new one.")
    expect(read("src/pages/AcceptInvitePage.jsx")).toContain("activateInvitedAccount")
    expect(read("src/pages/AcceptInvitePage.jsx")).toContain("inviteHashSession")
    expect(read("src/pages/AcceptInvitePage.jsx")).toContain("setSession")
    expect(read("src/lib/inviteActivation.js")).toContain("activate_invited_account")
  })

  it("gives employers an account-security route without opening admin settings", () => {
    expect(read("src/App.jsx")).toContain('path="security"')
    expect(read("src/pages/SettingsPage.jsx")).toContain('Navigate to="/company/security"')
    expect(read("src/pages/AccountSecurityPage.jsx")).toContain("ChangePasswordForm")
  })

  it("keeps invitation CORS fail-closed and origin-specific", () => {
    const source = read("supabase/functions/_shared/cors.ts")
    expect(source).toContain("ALLOWED_ORIGINS")
    expect(source).not.toContain('Access-Control-Allow-Origin": "*"')
    expect(source).toContain('origin === "null"')
  })

  it("binds invitation ownership to invited_at as well as the claim token", () => {
    const source = read("supabase/local/auth_phase7_session_security.sql")
    expect(source).toContain("user_invited")
    expect(source).toContain("revoke all on function public.handle_new_user()")
  })

  it("keeps invitation resend on the existing invite functions", () => {
    expect(read("supabase/functions/create-client/index.ts")).toContain('body.action === "resend"')
    expect(read("supabase/functions/create-developer/index.ts")).toContain('body.action === "resend"')
    expect(read("supabase/functions/create-employer/index.ts")).toContain('body.action === "resend"')
    expect(read("supabase/functions/_shared/inviteSecurity.ts")).toContain("resendPendingInvite")
  })

  it("requires a matching role on each dedicated sign-in page", () => {
    const app = read("src/App.jsx")
    const auth = read("src/context/AuthContext.jsx")
    expect(app).toContain('path="/login/:role"')
    expect(app).toContain("LoginChooserPage")
    expect(auth).toContain("expectedRole")
    expect(auth).toContain("nextProfile?.role !== expectedRole")
    expect(auth).toContain("await supabase.auth.signOut()")
    expect(read("src/components/RequireAuth.jsx")).toContain("signingIn && session")
  })

  it("treats unauthenticated invitation calls as unauthorized in function source", () => {
    expect(read("supabase/functions/create-client/index.ts")).toContain("Sign in as an admin before managing clients.")
    expect(read("supabase/functions/create-client/index.ts")).toContain("401")
  })

  it("keeps public registration on a server allowlist and GoTrue OTP", () => {
    const app = read("src/App.jsx")
    const fn = read("supabase/functions/register-account/index.ts")
    const sql = read("supabase/local/auth_phase9_registration.sql")
    expect(app).toContain('path="/signup/developer"')
    expect(app).toContain('path="/signup/employer"')
    expect(app).toContain('path="/signup/developer/password"')
    expect(app).toContain('path="/signup/employer/password"')
    expect(app).not.toContain('path="/signup/admin"')
    expect(app).not.toContain('path="/signup/client"')
    expect(fn).toContain('PUBLIC_ROLES = new Set(["developer", "employer"])')
    expect(fn).toContain("email_confirm: false")
    expect(fn).toContain('type: "signup"')
    expect(fn).toContain('action === "set_password"')
    expect(fn).toContain("pending_verification")
    expect(fn.split("createUser")[1].split("})")[0]).not.toContain("password")
    expect(fn).not.toMatch(/Math\.random/)
    expect(read("src/lib/registerApi.js")).not.toMatch(/SERVICE_ROLE|service_role/)
    expect(read("src/pages/SignupPage.jsx")).not.toMatch(/SERVICE_ROLE|service_role/)
    expect(read("src/pages/SignupPage.jsx")).not.toContain("signup-password")
    expect(read("src/pages/VerifyEmailPage.jsx")).not.toMatch(/SERVICE_ROLE|service_role/)
    expect(read("src/lib/publicProjectTrackingApi.js")).not.toMatch(/SERVICE_ROLE|service_role/)
    expect(read("src/pages/PublicProjectTrackPage.jsx")).not.toMatch(/SERVICE_ROLE|service_role/)
    expect(read("src/pages/SetupPasswordPage.jsx")).toContain("setRegistrationPassword")
    expect(sql).toContain("account_origin")
    expect(sql).toContain("account.account_origin = 'public'")
    expect(sql).toContain("complete_public_password_setup")
    expect(sql).toContain("registration_setup_state")
    expect(read("supabase/local/auth_phase9_remove_unconfirmed_password_guard.sql")).toContain("drop function if exists public.preserve_unconfirmed_password()")
    expect(read("supabase/config.toml")).toContain("enable_signup = true")
    expect(read("supabase/local/auth_phase10_google.sql")).toContain("Native email registration is closed.")
    expect(read("supabase/config.toml")).toContain("skip_nonce_check = false")
    expect(read("src/context/AuthContext.jsx")).toContain("signInWithIdToken")
    expect(read("src/lib/googleAuth.js")).toContain("SHA-256")
    expect(read("src/pages/LoginPage.jsx")).toContain("isPublicSignupRole")
    expect(read("src/pages/AcceptInvitePage.jsx")).toContain('account_origin !== "public"')
  })
})

import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { describe, expect, it } from "vitest"
import { accountStatusError } from "../lib/accountStatus.js"

const root = resolve(import.meta.dirname, "../..")

function read(relativePath) {
  return readFileSync(resolve(root, relativePath), "utf8")
}

describe("phase 11B administrative approval contracts", () => {
  it("routes status changes through the compare-and-swap administrator RPC", () => {
    const source = read("src/lib/accountStatus.js")
    expect(source).toContain('rpc("admin_apply_account_status"')
    expect(source).toContain("p_expected_status: fromStatus")
    expect(source).toContain("The account status has changed. Reload and try again.")
    expect(source).not.toContain('.from("profiles").update({ status: toStatus })')
  })

  it("keeps invite resend closed for public registrations", () => {
    const source = read("supabase/functions/_shared/inviteSecurity.ts")
    expect(source).toContain('account_origin === "public"')
    expect(source).toContain("Public registrations cannot receive an invitation resend.")
    expect(source).toContain("Only a pending invitation can be resent.")
  })

  it("keeps readiness review on a security-definer administrator RPC", () => {
    const sql = read("supabase/local/auth_phase11_admin_approval.sql")
    const rollback = read("supabase/local/auth_phase11_admin_approval_rollback.sql")
    expect(sql).toContain("admin_list_account_readiness")
    expect(rollback).toContain("profiles_guard_status_cas")
    expect(sql).toContain("An active administrator is required.")
    expect(sql).toContain("security definer")
    expect(sql).toContain("set search_path = public")
    expect(sql).toContain("grant execute on function public.admin_list_account_readiness(uuid[]) to authenticated")
    expect(sql).not.toContain("grant select on table public.registration_setup_state to authenticated")
    expect(sql).toContain("account_lifecycle_audit")
    expect(sql).toContain("account.approved")
    expect(sql).toContain("account.rejected")
    expect(sql).not.toContain("enqueue_notification_email")
    expect(sql).not.toContain("public.create_notification")
    expect(sql).toContain("These inserts do not call create_notification()")
    expect(sql).toContain("profiles_guard_status_cas")
    expect(sql).toContain("Account status changes must use the administrator approval contract.")
    expect(sql).toContain("crm.account_status_cas")
    expect(sql).toContain("cleanup_unfinished_registration_records")
    expect(read("supabase/functions/register-account/index.ts")).toContain("cleanup_unfinished_registration_records")
  })

  it("maps stale status conflicts to a reload message", () => {
    expect(accountStatusError({ message: "The account status has changed. Reload and try again." }))
      .toBe("The account status has changed. Reload and try again.")
  })

  it("includes client accounts in the Phase 16A readiness contract", () => {
    const sql = read("supabase/local/phase16a_client_account_readiness.sql")
    const rollback = read("supabase/local/phase16a_client_account_readiness_rollback.sql")
    expect(sql).toContain("profiles.role in ('client', 'developer', 'employer')")
    expect(sql).toContain("account.role is distinct from 'client'")
    expect(sql).toContain("grant execute on function public.admin_list_account_readiness(uuid[]) to authenticated")
    expect(rollback).toContain("profiles.role in ('developer', 'employer')")
    expect(rollback).toContain("Only developer and employer accounts can be approved here.")
  })

  it("loads readiness through the batched administrator RPC", () => {
    const source = read("src/lib/accountReadiness.js")
    expect(source).toContain('rpc("admin_list_account_readiness"')
    expect(source).toContain("READINESS_BATCH_LIMIT = 200")
    expect(source).not.toContain("registration_setup_state")
  })
})

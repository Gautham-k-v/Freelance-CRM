import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { describe, expect, it } from "vitest"

const root = resolve(import.meta.dirname, "../..")

function read(relativePath) {
  return readFileSync(resolve(root, relativePath), "utf8")
}

describe("phase 12 relationship integrity audit contracts", () => {
  it("separates confirmed defects from review items and optional relationships", () => {
    const sql = read("supabase/local/relationship_integrity_audit.sql")
    expect(sql).toContain("confirmed_invalid_relationships")
    expect(sql).toContain("requires_review")
    expect(sql).toContain("legitimate_optional_relationships")
    expect(sql).toContain("converted_lead_unassigned_projects")
    expect(sql).toContain("converted_lead_different_client_projects")
    expect(sql).toContain("set transaction read only")
    expect(sql).not.toContain("update public.projects")
  })

  it("documents installation and rollback for the new linking contract", () => {
    const order = read("supabase/SQL_EXECUTION_ORDER.md")
    expect(order).toContain("supabase/local/lead_project_client_linking.sql")
    expect(order).toContain("supabase/local/create_project_atomic.sql")
    expect(order).toContain("supabase/local/project_create_client_insert_privilege.sql")
    expect(order).toContain("supabase/local/relationship_integrity_audit.sql")
  })
})

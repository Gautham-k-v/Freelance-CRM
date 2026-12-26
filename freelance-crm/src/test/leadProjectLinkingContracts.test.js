import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { describe, expect, it } from "vitest"

const root = resolve(import.meta.dirname, "../..")

function read(relativePath) {
  return readFileSync(resolve(root, relativePath), "utf8")
}

describe("phase 12 lead-project linking contracts", () => {
  it("reviews converted lead projects without granting access", () => {
    const sql = read("supabase/local/lead_project_client_linking.sql")
    expect(sql).toContain("review_converted_lead_projects")
    expect(sql).toContain("Does not grant project access.")
    expect(sql).toContain("An active admin is required to review lead projects.")
    expect(sql).toContain("security definer")
    expect(sql).toContain("set search_path = pg_catalog, public, pg_temp")
  })

  it("links only confirmed unassigned projects through the trusted reassignment RPC", () => {
    const sql = read("supabase/local/lead_project_client_linking.sql")
    expect(sql).toContain("link_lead_unassigned_projects")
    expect(sql).toContain("reassign_project_client_expected")
    expect(sql).toContain("A selected project already has a client.")
    expect(sql).toContain("A selected project does not belong to this lead.")
    expect(sql).toContain("The lead client association has changed.")
    expect(sql).toContain("grant execute on function public.link_lead_unassigned_projects(integer, uuid, integer[]) to authenticated")
    expect(sql).not.toContain("update public.projects")
  })

  it("creates projects atomically and assigns a client through reassignment", () => {
    const sql = read("supabase/local/create_project_atomic.sql")
    expect(sql).toContain("create_project_atomic")
    expect(sql).toContain("reassign_project_client_expected")
    expect(sql).toContain("client_user_id")
    expect(sql).toContain("null,")
  })

  it("submits the originally confirmed lead client instead of a refreshed association", () => {
    const source = read("src/pages/LeadsAdminPage.jsx")
    expect(source).toContain("confirmedLink.clientId")
    expect(source).toContain("confirmedLink.leadId")
    expect(source).toContain("confirmedLink.projectIds")
    expect(source).toContain("The lead's client association changed.")
    expect(source).toContain("linkLeadUnassignedProjects(\n        confirmedLink.leadId,\n        confirmedLink.clientId,\n        confirmedLink.projectIds,")
  })

  it("keeps conversion from writing project clients", () => {
    const source = read("supabase/functions/create-client/index.ts")
    expect(source).toContain('.from("leads")')
    expect(source).not.toContain("reassign_project_client")
    expect(source).not.toContain("link_lead_unassigned_projects")
  })
})

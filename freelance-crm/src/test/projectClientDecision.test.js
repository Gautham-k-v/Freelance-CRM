import { describe, expect, it } from "vitest"
import { projectClientDecision } from "../lib/projectValidation.js"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const lead = { id: 2, client_user_id: "client-1" }

describe("project client relationship decisions", () => {
  it("suggests confirmation before creating a project with the lead client", () => {
    const decision = projectClientDecision({
      mode: "create",
      form: { leadId: "2", clientUserId: "client-1" },
      lead,
    })
    expect(decision.needsConfirmation).toBe(true)
    expect(decision.kind).toBe("link_suggested")
  })

  it("allows intentional unlinked project creation without a client confirmation", () => {
    const decision = projectClientDecision({
      mode: "create",
      form: { leadId: "2", clientUserId: "" },
      lead,
    })
    expect(decision.needsConfirmation).toBe(false)
    expect(decision.kind).toBe("unlinked")
  })

  it("requires confirmation before creating a project with a different client", () => {
    const decision = projectClientDecision({
      mode: "create",
      form: { leadId: "2", clientUserId: "client-2" },
      lead,
    })
    expect(decision.needsConfirmation).toBe(true)
    expect(decision.kind).toBe("link_selected")
  })

  it("does not treat an unchanged existing mismatch as a new confirmation", () => {
    const decision = projectClientDecision({
      mode: "edit",
      originalClientUserId: "client-2",
      originalLeadId: 2,
      form: { leadId: "2", clientUserId: "client-2" },
      lead,
    })
    expect(decision.needsConfirmation).toBe(false)
  })

  it("requires confirmation before saving a newly introduced mismatch", () => {
    const decision = projectClientDecision({
      mode: "edit",
      originalClientUserId: "client-1",
      originalLeadId: 2,
      form: { leadId: "2", clientUserId: "client-2" },
      lead,
    })
    expect(decision.needsConfirmation).toBe(true)
    expect(decision.kind).toBe("mismatch")
  })

  it("creates projects through the atomic RPC instead of a direct client insert", () => {
    const source = readFileSync(resolve(import.meta.dirname, "../lib/projectsApi.js"), "utf8")
    expect(source).toContain('rpc("create_project_atomic"')
    expect(source).not.toContain('.from("projects").insert')
  })
})

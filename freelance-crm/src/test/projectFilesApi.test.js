import { describe, expect, it } from "vitest"
import { projectFilePathProblem } from "../lib/projectFilesApi.js"

describe("project file path checks", () => {
  it("accepts a project, uploader, and file path", () => {
    expect(projectFilePathProblem("2/user-a/123-report.pdf", 2)).toBe("")
  })

  it("rejects traversal, mismatched projects, and incomplete paths", () => {
    expect(projectFilePathProblem("2/user-a/../secret.pdf", 2)).toMatch(/not allowed/)
    expect(projectFilePathProblem("3/user-a/123-report.pdf", 2)).toMatch(/does not belong/)
    expect(projectFilePathProblem("2/user-a", 2)).toMatch(/not allowed/)
  })
})

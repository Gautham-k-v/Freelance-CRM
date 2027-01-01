import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import { describe, expect, it } from "vitest"

const css = readFileSync(resolve(process.cwd(), "src/index.css"), "utf8")

describe("design tokens", () => {
  it("keeps the established indigo brand as the primary token", () => {
    expect(css).toContain("--indigo: #4f46e5")
    expect(css).toContain("--muted: #5b6472")
    expect(css).toContain("--faint: #616b78")
    expect(css).toContain("--brand-primary: var(--indigo)")
    expect(css).toContain("--brand-primary-hover: var(--indigo-hover)")
    expect(css).toContain("--brand-foreground:")
  })

  it("defines semantic status, surface, and control tokens", () => {
    for (const token of [
      "--danger:",
      "--success:",
      "--warning:",
      "--info:",
      "--error:",
      "--surface-elevated:",
      "--text-secondary:",
      "--focus-ring:",
      "--disabled-opacity:",
      "--control-height:",
      "--content-width:",
      "--z-dialog:",
      "--z-menu:",
      "--z-toast:",
    ]) {
      expect(css).toContain(token)
    }
  })

  it("does not keep duplicated body hex colors after tokenization", () => {
    const body = css.slice(css.indexOf("*,"))
    expect(body).not.toMatch(/#[0-9a-fA-F]{3,8}/)
  })

  it("styles meeting, team, and filter controls with the shared field system", () => {
    expect(css).toContain(".meeting-settings select")
    expect(css).toContain(".meeting-schedule input")
    expect(css).toContain(".team-list select")
    expect(css).toContain(".filter input")
    expect(css).toContain("--media-tile:")
  })

  it("keeps admin dashboard stats in a single column on the narrowest phones", () => {
    expect(css).toContain(".admin-stats {\n  grid-template-columns: minmax(0, 1fr);")
    expect(css).toContain(".stat-card {\n  min-width: 0;")
  })

  it("keeps tables from compressing readiness and date columns", () => {
    expect(css).toContain(".data {\n  width: max-content;\n  min-width: 100%;")
    expect(css).toContain(".data th {\n  text-align: left;")
    expect(css).toContain("white-space: nowrap;")
    expect(css).toContain(".data th.col-date,\n.data td.col-date {")
    expect(css).toContain(".readiness-compact .readiness-list {\n  grid-template-columns: 1fr;")
    expect(css).toContain(".data td:has(.readiness-compact) {\n  min-width: 12.5rem;")
    expect(css).toContain("@container table-region (max-width: 1319px)")
    expect(css).toContain("@media (min-width: 1440px)")
    expect(css).toContain(".content {\n    max-width: none;")
    expect(css).toContain(".data td:not(.col-actions):not(.col-date):not(:has(.readiness-compact)):not(:has(.badge)) {\n  max-width: 16rem;")
  })

  it("keeps the shared header search placeholder readable on the narrowest phones", () => {
    expect(css).toContain(".search input:placeholder-shown {\n  padding-right: 12px;")
    expect(css).toContain(".topbar-search {\n    max-width: none;\n    min-width: 7.5rem;")
    expect(css).toContain("@media (max-width: 359px) {\n  .topbar .activity-chip {\n    display: none;")
  })
})

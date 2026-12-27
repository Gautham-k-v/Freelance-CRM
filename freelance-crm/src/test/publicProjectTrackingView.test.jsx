import { render, screen } from "@testing-library/react"
import { describe, expect, it } from "vitest"
import PublicProjectTrackingView from "../components/projects/PublicProjectTrackingView.jsx"
import { publicTrackingProjection } from "../lib/publicTrackingProjection.js"

describe("public project tracking view", () => {
  it("renders only the approved public allowlist", () => {
    const projection = publicTrackingProjection({
      public_title: "Public rebuild",
      public_status: "in_progress",
      progress: null,
      deadline: null,
      milestones: [{ public_title: "Approved milestone", status: "pending", detail: "secret" }],
      updates: [{ public_body: "Approved update", created_at: "2026-12-27T01:00:00Z", author_id: "hidden" }],
      last_public_update_at: "2026-12-27T01:00:00Z",
      name: "Internal name",
      description: "Internal description",
    })
    expect(projection).toEqual({
      public_title: "Public rebuild",
      public_status: "in_progress",
      progress: null,
      deadline: null,
      milestones: [{ public_title: "Approved milestone", status: "pending" }],
      updates: [{ public_body: "Approved update", created_at: "2026-12-27T01:00:00Z" }],
      last_public_update_at: "2026-12-27T01:00:00Z",
    })
    render(<PublicProjectTrackingView projection={projection} />)
    expect(screen.getByText("Public rebuild")).toBeInTheDocument()
    expect(screen.getByText("Unknown")).toBeInTheDocument()
    expect(screen.getByText("Not shown")).toBeInTheDocument()
    expect(screen.queryByText("Internal name")).not.toBeInTheDocument()
    expect(screen.queryByText("secret")).not.toBeInTheDocument()
    expect(screen.queryByText("hidden")).not.toBeInTheDocument()
  })

  it("renders HTML-like public content as plain text", () => {
    render(
      <PublicProjectTrackingView
        projection={{
          public_title: "Public rebuild",
          public_status: "planning",
          progress: 40,
          deadline: "2026-12-31",
          milestones: [],
          updates: [{ public_body: "<img src=x onerror=alert(1)>", created_at: "2026-12-27T01:00:00Z" }],
          last_public_update_at: null,
        }}
      />,
    )
    expect(screen.getByText("<img src=x onerror=alert(1)>")).toBeInTheDocument()
    expect(document.querySelector("img")).toBeNull()
  })

  it("shows empty milestone and update states", () => {
    render(
      <PublicProjectTrackingView
        projection={{
          public_title: "Public rebuild",
          public_status: null,
          progress: null,
          deadline: null,
          milestones: [],
          updates: [],
          last_public_update_at: null,
        }}
      />,
    )
    expect(screen.getByText("No public milestones have been approved.")).toBeInTheDocument()
    expect(screen.getByText("No public updates have been approved.")).toBeInTheDocument()
  })
})

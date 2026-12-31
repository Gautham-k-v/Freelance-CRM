import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { describe, expect, it } from "vitest"
import GlobalSearch from "../components/GlobalSearch.jsx"

describe("shared header search", () => {
  it("keeps the accessible Search CRM name and clear control", async () => {
    const user = userEvent.setup()
    render(
      <MemoryRouter>
        <GlobalSearch role="admin" />
      </MemoryRouter>,
    )

    const search = screen.getByRole("searchbox", { name: "Search CRM" })
    expect(search).toHaveAttribute("placeholder", "Search CRM")
    await user.type(search, "Phase")
    expect(screen.getByRole("button", { name: "Clear search" })).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Clear search" }))
    expect(search).toHaveValue("")
  })
})

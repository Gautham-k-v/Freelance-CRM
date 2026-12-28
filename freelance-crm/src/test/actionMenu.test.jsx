import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import ActionMenu from "../components/ActionMenu.jsx"

describe("table action menu", () => {
  it("opens from the keyboard and restores focus after Escape", async () => {
    const user = userEvent.setup()
    const onSelect = vi.fn()
    render(
      <ActionMenu
        label="More"
        items={[
          { id: "edit", label: "Edit record", onSelect },
          { id: "delete", label: "Delete", tone: "danger", onSelect },
        ]}
      />,
    )

    const trigger = screen.getByRole("button", { name: "More" })
    trigger.focus()
    await user.keyboard("{Enter}")
    expect(screen.getByRole("menu")).toBeInTheDocument()
    expect(screen.getByRole("menuitem", { name: "Edit record" })).toHaveFocus()

    await user.keyboard("{Escape}")
    expect(screen.queryByRole("menu")).not.toBeInTheDocument()
    expect(trigger).toHaveFocus()
    expect(onSelect).not.toHaveBeenCalled()
  })

  it("runs the chosen action and closes the menu", async () => {
    const user = userEvent.setup()
    const onSelect = vi.fn()
    render(<ActionMenu label="More" items={[{ id: "convert", label: "Convert to client", onSelect }]} />)

    await user.click(screen.getByRole("button", { name: "More" }))
    await user.click(screen.getByRole("menuitem", { name: "Convert to client" }))
    expect(onSelect).toHaveBeenCalledTimes(1)
    expect(screen.queryByRole("menu")).not.toBeInTheDocument()
  })
})

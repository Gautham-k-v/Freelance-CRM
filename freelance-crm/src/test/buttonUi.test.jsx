import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import Button from "../components/Button.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"

describe("shared buttons", () => {
  it("keeps the primary brand class and blocks disabled clicks", async () => {
    const user = userEvent.setup()
    const onClick = vi.fn()
    render(
      <PrimaryButton disabled onClick={onClick}>
        Save
      </PrimaryButton>,
    )
    const button = screen.getByRole("button", { name: "Save" })
    expect(button).toHaveClass("btn", "btn-primary")
    expect(button).toBeDisabled()
    await user.click(button)
    expect(onClick).not.toHaveBeenCalled()
  })

  it("prevents duplicate submits while loading", async () => {
    const user = userEvent.setup()
    const onClick = vi.fn()
    render(
      <Button loading onClick={onClick}>
        Send
      </Button>,
    )
    const button = screen.getByRole("button", { name: "Send" })
    expect(button).toHaveAttribute("aria-busy", "true")
    expect(button).toBeDisabled()
    await user.click(button)
    expect(onClick).not.toHaveBeenCalled()
  })

  it("supports outline, ghost, and danger variants", () => {
    render(
      <>
        <Button variant="outline">Cancel</Button>
        <Button variant="ghost">More</Button>
        <Button variant="danger">Delete</Button>
      </>,
    )
    expect(screen.getByRole("button", { name: "Cancel" })).toHaveClass("btn-outline")
    expect(screen.getByRole("button", { name: "More" })).toHaveClass("btn-ghost")
    expect(screen.getByRole("button", { name: "Delete" })).toHaveClass("btn-danger")
  })
})

import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import Modal from "../components/Modal.jsx"

describe("modal focus management", () => {
  it("moves focus to the first field when the dialog contains a form control", () => {
    render(
      <Modal title="Edit record" onClose={() => {}}>
        <label htmlFor="record-name">Name</label>
        <input id="record-name" />
      </Modal>,
    )
    expect(screen.getByLabelText("Name")).toHaveFocus()
  })

  it("moves focus into a confirmation dialog that has no form fields", () => {
    render(
      <div>
        <button type="button">Rotate link</button>
        <Modal title="Rotate tracking link?" onClose={() => {}}>
          <div className="form-actions">
            <button type="button">Cancel</button>
            <button type="button">Confirm rotate link</button>
          </div>
        </Modal>
      </div>,
    )
    const dialog = screen.getByRole("dialog")
    expect(dialog.contains(document.activeElement)).toBe(true)
    expect(screen.getByRole("button", { name: "Rotate link" })).not.toHaveFocus()
  })

  it("restores the previously focused control after the dialog closes", async () => {
    const user = userEvent.setup()
    const onClose = vi.fn()
    const view = render(
      <div>
        <button type="button">Open confirm</button>
      </div>,
    )
    await user.click(screen.getByRole("button", { name: "Open confirm" }))
    view.rerender(
      <div>
        <button type="button">Open confirm</button>
        <Modal title="Confirm action" onClose={onClose}>
          <button type="button">Cancel</button>
        </Modal>
      </div>,
    )
    expect(screen.getByRole("dialog").contains(document.activeElement)).toBe(true)
    await user.keyboard("{Escape}")
    expect(onClose).toHaveBeenCalled()
    view.rerender(
      <div>
        <button type="button">Open confirm</button>
      </div>,
    )
    expect(screen.getByRole("button", { name: "Open confirm" })).toHaveFocus()
  })

  it("keeps Tab focus inside the dialog", async () => {
    const user = userEvent.setup()
    render(
      <Modal title="Confirm action" onClose={() => {}}>
        <button type="button">Cancel</button>
        <button type="button">Confirm</button>
      </Modal>,
    )
    const cancel = screen.getByRole("button", { name: "Cancel" })
    const confirm = screen.getByRole("button", { name: "Confirm" })
    const close = screen.getByRole("button", { name: "Close" })
    confirm.focus()
    await user.tab()
    expect(close).toHaveFocus()
    await user.tab({ shift: true })
    expect(confirm).toHaveFocus()
    cancel.focus()
  })
})

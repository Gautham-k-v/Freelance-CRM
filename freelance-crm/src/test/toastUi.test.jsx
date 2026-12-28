import { act, render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import { ToastProvider, useToast } from "../context/ToastContext.jsx"
import { safeToastText } from "../lib/toastText.js"

function Probe() {
  const toast = useToast()
  return (
    <div>
      <button type="button" onClick={() => toast.success("Lead saved.")}>Save lead</button>
      <button type="button" onClick={() => toast.success("Lead saved.")}>Save lead again</button>
      <button type="button" onClick={() => toast.error("JWT token leaked")}>Unsafe error</button>
      <button type="button" onClick={() => toast.info("Queue item one")}>Queue one</button>
      <button type="button" onClick={() => toast.info("Queue item two")}>Queue two</button>
      <button type="button" onClick={() => toast.info("Queue item three")}>Queue three</button>
      <button type="button" onClick={() => toast.info("Queue item four")}>Queue four</button>
      <button type="button" onClick={() => toast.info("Queue item five")}>Queue five</button>
    </div>
  )
}

describe("shared toast system", () => {
  it("announces a success toast and allows manual dismissal", async () => {
    const user = userEvent.setup()
    render(
      <ToastProvider>
        <Probe />
      </ToastProvider>,
    )
    await user.click(screen.getByRole("button", { name: "Save lead" }))
    expect(screen.getByRole("status")).toHaveTextContent("Lead saved.")
    await user.click(screen.getByRole("button", { name: "Dismiss" }))
    expect(screen.queryByText("Lead saved.")).not.toBeInTheDocument()
  })

  it("suppresses duplicate toasts and hides raw secrets", async () => {
    const user = userEvent.setup()
    render(
      <ToastProvider>
        <Probe />
      </ToastProvider>,
    )
    await user.click(screen.getByRole("button", { name: "Save lead" }))
    await user.click(screen.getByRole("button", { name: "Save lead again" }))
    expect(screen.getAllByText("Lead saved.")).toHaveLength(1)
    await user.click(screen.getByRole("button", { name: "Unsafe error" }))
    expect(screen.getByRole("alert")).toHaveTextContent("The operation could not be completed.")
    expect(screen.queryByText("JWT token leaked")).not.toBeInTheDocument()
  })

  it("keeps the queue bounded", async () => {
    const user = userEvent.setup()
    render(
      <ToastProvider>
        <Probe />
      </ToastProvider>,
    )
    await user.click(screen.getByRole("button", { name: "Queue one" }))
    await user.click(screen.getByRole("button", { name: "Queue two" }))
    await user.click(screen.getByRole("button", { name: "Queue three" }))
    await user.click(screen.getByRole("button", { name: "Queue four" }))
    await user.click(screen.getByRole("button", { name: "Queue five" }))
    expect(screen.getAllByRole("status")).toHaveLength(4)
    expect(screen.queryByText("Queue item one")).not.toBeInTheDocument()
    expect(screen.getByText("Queue item five")).toBeInTheDocument()
  })

  it("auto-dismisses success toasts", async () => {
    vi.useFakeTimers()
    render(
      <ToastProvider>
        <Probe />
      </ToastProvider>,
    )
    await act(async () => {
      screen.getByRole("button", { name: "Save lead" }).click()
    })
    expect(screen.getByText("Lead saved.")).toBeInTheDocument()
    await act(async () => {
      await vi.advanceTimersByTimeAsync(4000)
    })
    expect(screen.queryByText("Lead saved.")).not.toBeInTheDocument()
    vi.useRealTimers()
  })
})

describe("toast text safety", () => {
  it("replaces raw backend errors", () => {
    expect(safeToastText("PGRST205 relation missing")).toBe("The operation could not be completed.")
  })
})

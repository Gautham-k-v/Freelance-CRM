import { render, screen } from "@testing-library/react"
import { describe, expect, it, vi } from "vitest"
import NotificationPreferences from "../components/NotificationPreferences.jsx"

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => ({ profile: { id: "user-1", role: "client" } }),
}))

vi.mock("../context/ToastContext.jsx", () => ({
  useToast: () => ({ success: vi.fn(), error: vi.fn() }),
}))

vi.mock("../lib/notificationPreferencesApi.js", async () => {
  const actual = await vi.importActual("../lib/notificationPreferencesApi.js")
  return {
    ...actual,
    fetchNotificationPreferences: async () => ({
      status: "ready",
      prefs: actual.PREFERENCE_DEFAULTS,
      message: "",
    }),
  }
})

describe("notification preferences", () => {
  it("shows optional channel controls and the mandatory account notice", async () => {
    render(<NotificationPreferences />)
    expect(await screen.findByRole("heading", { name: "Notification preferences" })).toBeInTheDocument()
    expect(screen.getByText(/Account approval and rejection notices stay on/)).toBeInTheDocument()
    expect(screen.getAllByRole("checkbox").length).toBe(10)
    expect(screen.getByRole("button", { name: "Save notification preferences" })).toHaveClass("btn", "btn-primary")
  })
})

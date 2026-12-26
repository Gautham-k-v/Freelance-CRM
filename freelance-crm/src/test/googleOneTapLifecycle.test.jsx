import { render, waitFor } from "@testing-library/react"
import { MemoryRouter } from "react-router-dom"
import { beforeEach, describe, expect, it, vi } from "vitest"
import GoogleAuthPanel from "../components/GoogleAuthPanel.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import {
  clearGooglePromptShown,
  googlePromptAlreadyShown,
  markGooglePromptShown,
} from "../lib/googleAuth.js"

vi.mock("../lib/supabase.js", () => ({
  supabase: null,
  getSupabaseConfigError: () => "Supabase is not configured.",
}))

vi.mock("../context/AuthContext.jsx", async () => {
  const actual = await vi.importActual("../context/AuthContext.jsx")
  return {
    ...actual,
    useAuth: vi.fn(),
  }
})

const prompt = vi.fn()
const initialize = vi.fn()
const cancel = vi.fn()

vi.mock("../lib/googleAuth.js", async () => {
  const actual = await vi.importActual("../lib/googleAuth.js")
  return {
    ...actual,
    googleAuthConfigured: () => true,
    googleClientId: () => "test-google-client.apps.googleusercontent.com",
    createGoogleNonce: vi.fn(async () => ({ raw: "raw-nonce", hashed: "hashed-nonce" })),
    loadGoogleIdentityScript: vi.fn(async () => ({
      accounts: {
        id: {
          initialize,
          prompt,
          cancel,
        },
      },
    })),
  }
})

function signedOutAuth() {
  return {
    signInWithGoogle: vi.fn(async () => ""),
    signInWithGoogleIdToken: vi.fn(async () => ""),
    registerWithGoogleCredential: vi.fn(async () => ""),
    session: null,
    googleReturnError: "",
  }
}

function renderPanel() {
  useAuth.mockReturnValue(signedOutAuth())
  return render(
    <MemoryRouter>
      <GoogleAuthPanel role="employer" mode="login" />
    </MemoryRouter>,
  )
}

describe("Google One-Tap prompt lifecycle", () => {
  beforeEach(() => {
    sessionStorage.clear()
    prompt.mockReset()
    initialize.mockReset()
    cancel.mockReset()
    window.google = {
      accounts: {
        id: {
          initialize,
          prompt,
          cancel,
        },
      },
    }
  })

  it("prompts once on the first signed-out login visit", async () => {
    renderPanel()
    await waitFor(() => expect(prompt).toHaveBeenCalledTimes(1))
    expect(initialize).toHaveBeenCalledWith(expect.objectContaining({
      nonce: "hashed-nonce",
      auto_select: false,
      use_fedcm_for_prompt: true,
    }))
    expect(googlePromptAlreadyShown()).toBe(true)
  })

  it("does not prompt again after a rerender in the same signed-out visit", async () => {
    const view = renderPanel()
    await waitFor(() => expect(prompt).toHaveBeenCalledTimes(1))
    view.rerender(
      <MemoryRouter>
        <GoogleAuthPanel role="employer" mode="login" />
      </MemoryRouter>,
    )
    await waitFor(() => expect(initialize).toHaveBeenCalled())
    expect(prompt).toHaveBeenCalledTimes(1)
  })

  it("suppresses a remount prompt until logout clears the prompt state", async () => {
    const first = renderPanel()
    await waitFor(() => expect(prompt).toHaveBeenCalledTimes(1))
    first.unmount()
    const second = renderPanel()
    await waitFor(() => expect(initialize).toHaveBeenCalled())
    expect(prompt).toHaveBeenCalledTimes(1)
    second.unmount()

    clearGooglePromptShown()
    renderPanel()
    await waitFor(() => expect(prompt).toHaveBeenCalledTimes(2))
  })

  it("allows One-Tap again after logout in the same tab", async () => {
    const view = renderPanel()
    await waitFor(() => expect(prompt).toHaveBeenCalledTimes(1))
    view.unmount()
    markGooglePromptShown()
    expect(googlePromptAlreadyShown()).toBe(true)

    clearGooglePromptShown()
    renderPanel()
    await waitFor(() => expect(prompt).toHaveBeenCalledTimes(2))
    expect(initialize).toHaveBeenLastCalledWith(expect.objectContaining({
      nonce: "hashed-nonce",
    }))
  })
})

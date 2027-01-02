import { beforeEach, describe, expect, it, vi } from "vitest"

const inMock = vi.fn()
const selectMock = vi.fn(() => ({ in: inMock }))
const fromMock = vi.fn(() => ({ select: selectMock }))

vi.mock("../lib/supabase.js", () => ({
  supabase: {
    from: (...args) => fromMock(...args),
  },
}))

import { fetchEmployerPayments } from "../lib/employersApi.js"

describe("fetchEmployerPayments (DEF-17B-03)", () => {
  beforeEach(() => {
    fromMock.mockClear()
    selectMock.mockClear()
    inMock.mockReset()
  })

  it("returns connected with null total and issues no SQL query when employer has no projects", async () => {
    const res = await fetchEmployerPayments([])
    expect(res).toEqual({ connected: true, total: null })
    expect(fromMock).not.toHaveBeenCalled()
  })

  it("queries payments by project_id instead of nonexistent employer columns and sums valid amounts", async () => {
    inMock.mockResolvedValue({
      data: [
        { id: 1, project_id: 10, amount: 25000 },
        { id: 2, project_id: 11, amount: 15000 },
      ],
      error: null,
    })

    const res = await fetchEmployerPayments([10, 11, 10])
    expect(fromMock).toHaveBeenCalledWith("payments")
    expect(selectMock).toHaveBeenCalledWith("id, project_id, amount")
    expect(inMock).toHaveBeenCalledWith("project_id", [10, 11])
    expect(res).toEqual({ connected: true, total: 40000 })
  })
})

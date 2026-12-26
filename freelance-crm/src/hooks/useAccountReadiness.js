import { useCallback, useEffect, useState } from "react"
import { fetchAccountReadiness } from "../lib/accountReadiness.js"

const IDLE = { status: "idle", byId: {}, rows: [], message: "" }

export function useAccountReadiness(userIds, enabled) {
  const [state, setState] = useState(IDLE)
  const key = (userIds || []).filter(Boolean).join(",")

  const reload = useCallback(() => {
    if (!enabled) {
      setState(IDLE)
      return Promise.resolve()
    }
    setState((current) => ({ ...current, status: "loading", message: "" }))
    return fetchAccountReadiness(key ? key.split(",") : []).then(setState)
  }, [enabled, key])

  useEffect(() => {
    if (!enabled) return undefined
    let active = true
    fetchAccountReadiness(key ? key.split(",") : []).then((next) => {
      if (active) setState(next)
    })
    return () => {
      active = false
    }
  }, [enabled, key])

  if (!enabled) return { ...IDLE, reload }
  if (state.status === "idle") return { ...state, status: "loading", reload }
  return { ...state, reload }
}

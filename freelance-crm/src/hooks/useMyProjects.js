import { useEffect, useState } from "react"
import { loadRows } from "../lib/crmAccess.js"

export function useMyProjects() {
  const [result, setResult] = useState({ rows: [], status: "loading" })

  useEffect(() => {
    let active = true
    loadRows("projects", { limit: 100 }).then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  return result
}

import { useEffect, useState } from "react"
import { supabase } from "../lib/supabase.js"

export default function PersonName({ userId, empty = "Not assigned" }) {
  const [name, setName] = useState("")

  useEffect(() => {
    if (!userId || !supabase) return undefined
    let active = true
    supabase
      .from("profiles")
      .select("full_name, email")
      .eq("id", userId)
      .maybeSingle()
      .then(({ data }) => {
        if (!active) return
        setName(data?.full_name || data?.email || "")
      })
    return () => {
      active = false
    }
  }, [userId])

  if (!userId) return empty
  return name || "Assigned account"
}

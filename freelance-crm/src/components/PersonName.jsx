import { useEffect, useState } from "react"
import { supabase } from "../lib/supabase.js"

export default function PersonName({ userId, empty = "Not assigned" }) {
  const [name, setName] = useState("")

  useEffect(() => {
    if (!userId || !supabase) return undefined
    let active = true
    supabase
      .rpc("profile_peer_names", { target_ids: [userId] })
      .then(({ data }) => {
        if (!active) return
        setName(data?.[0]?.full_name || "")
      })
    return () => {
      active = false
    }
  }, [userId])

  if (!userId) return empty
  return name || "Assigned account"
}

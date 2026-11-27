import { createContext, useContext, useMemo, useState } from "react"
import { activitySeed, leadsSeed, profileSeed } from "../data/mockData.js"
import { uid } from "../utils/format.js"

const CrmContext = createContext(null)

export function CrmProvider({ children }) {
  const [leads, setLeads] = useState(leadsSeed)
  const [activity, setActivity] = useState(activitySeed)
  const [profile, setProfile] = useState(profileSeed)
  const [leadQuery, setLeadQuery] = useState("")

  const value = useMemo(() => {
    function pushActivity(title, detail, href) {
      setActivity((prev) => [
        { id: uid(), title, detail, href, at: new Date().toISOString(), clientId: null },
        ...prev,
      ])
    }

    return {
      leads,
      activity,
      profile,
      leadQuery,
      setLeadQuery,
      addLead(input) {
        const lead = {
          id: uid(),
          name: input.name.trim(),
          company: input.company.trim(),
          email: input.email.trim(),
          phone: input.phone.trim(),
          source: input.source,
          status: input.status,
          notes: input.notes.trim(),
          createdAt: new Date().toISOString(),
        }
        setLeads((prev) => [lead, ...prev])
        pushActivity(`Lead added: ${lead.name}`, lead.company || lead.email, "/leads")
        return lead
      },
      removeLead(id) {
        const lead = leads.find((item) => item.id === id)
        setLeads((prev) => prev.filter((item) => item.id !== id))
        if (lead) pushActivity(`Lead removed: ${lead.name}`, lead.company || lead.email, "/leads")
      },
      updateProfile(next) {
        setProfile({
          name: next.name.trim(),
          email: next.email.trim(),
          business: next.business.trim(),
        })
      },
    }
  }, [leads, activity, profile, leadQuery])

  return <CrmContext.Provider value={value}>{children}</CrmContext.Provider>
}

// eslint-disable-next-line react-refresh/only-export-components -- hook is the public API for this provider
export function useCrm() {
  const context = useContext(CrmContext)
  if (!context) throw new Error("useCrm must be used within CrmProvider")
  return context
}

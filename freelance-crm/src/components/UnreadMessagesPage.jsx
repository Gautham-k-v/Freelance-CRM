import { useEffect, useState } from "react"
import { Link } from "react-router-dom"
import { useAuth } from "../context/AuthContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import {
  UNREAD_MESSAGE_LIMIT,
  loadPeople,
  loadUnreadMessages,
  markMessagesRead,
  subscribeUnreadRefresh,
} from "../lib/portalData.js"
import { PROJECT_PORTAL_COLUMNS } from "../lib/projectColumns.js"
import { projectName } from "../lib/projectFields.js"
import { supabase } from "../lib/supabase.js"
import { formatDateTime } from "../utils/format.js"
import ActivityNotifications from "./ActivityNotifications.jsx"
import EmptyState from "./EmptyState.jsx"
import ErrorState from "./ErrorState.jsx"
import LoadingState from "./LoadingState.jsx"
import PageHeader from "./PageHeader.jsx"

function preview(body) {
  const text = String(body || "").replace(/\s+/g, " ").trim()
  if (!text) return "No message text"
  return text.length > 140 ? `${text.slice(0, 139)}…` : text
}

function groupMessages(messages) {
  const groups = []
  const index = new Map()
  for (const message of messages) {
    let group = index.get(message.projectRef)
    if (!group) {
      group = { projectRef: message.projectRef, count: 0, latest: message, messageIds: [] }
      index.set(message.projectRef, group)
      groups.push(group)
    }
    group.count += 1
    group.messageIds.push(message.id)
  }
  return groups
}

export default function UnreadMessagesPage({ subtitle, projectPath }) {
  const { session } = useAuth()
  const userId = session?.user?.id
  const [items, setItems] = useState(null)
  const [marking, setMarking] = useState(false)
  const [notice, setNotice] = useState("")
  const [marked, setMarked] = useState(false)
  usePageTitle("Notifications")

  useEffect(() => {
    let active = true
    async function load() {
      const result = await loadUnreadMessages(userId)
      if (!active) return
      if (result.status !== "ready") {
        setItems({ status: "error", groups: [], truncated: false, namesError: false })
        return
      }
      const groups = groupMessages(result.messages)
      if (groups.length === 0 || !supabase) {
        setItems({ status: "ready", groups: [], truncated: result.truncated, namesError: false })
        return
      }
      const [projects, people] = await Promise.all([
        supabase.from("projects").select(PROJECT_PORTAL_COLUMNS).in("id", groups.map((group) => group.projectRef)),
        loadPeople(groups.map((group) => group.latest.authorId)),
      ])
      if (!active) return
      const names = new Map((people ?? []).map((person) => [person.id, person.full_name || person.email || ""]))
      const byId = new Map((projects.data ?? []).map((project) => [String(project.id), project]))
      setItems({
        status: "ready",
        truncated: result.truncated,
        namesError: Boolean(projects.error),
        groups: groups.map((group) => ({
          ...group,
          project: byId.get(group.projectRef) || null,
          author: names.get(group.latest.authorId) || "",
        })),
      })
    }
    load()
    const unsubscribe = subscribeUnreadRefresh(() => {
      if (active) load()
    })
    return () => {
      active = false
      unsubscribe()
    }
  }, [userId])

  async function markAll() {
    if (!userId || marking || items?.status !== "ready" || items.groups.length === 0) return
    setMarking(true)
    setNotice("")
    const result = await markMessagesRead(
      userId,
      items.groups.flatMap((group) => group.messageIds),
    )
    if (!result.ok) {
      setMarking(false)
      setMarked(false)
      setNotice(result.message)
      return
    }
    setMarked(true)
    setMarking(false)
  }

  const canMark = items?.status === "ready" && items.groups.length > 0

  return (
    <div className="stack">
      <PageHeader title="Notifications" subtitle={subtitle} />
      <section className="notice-section" aria-labelledby="messages-heading">
        <div className="section-toolbar">
          <div>
            <h2 id="messages-heading">Project messages</h2>
            <p className="limit-note">Unread messages from other people. Opening a project marks its loaded messages read.</p>
          </div>
          <button type="button" className="btn btn-secondary" disabled={!canMark || marking} onClick={markAll}>
            {marking ? "Marking…" : "Mark all messages read"}
          </button>
        </div>
      {notice ? <p className="form-banner">{notice}</p> : null}
      {marked && !marking ? <p className="limit-note">The listed messages were marked read.</p> : null}
      {!items ? <LoadingState label="Checking unread project messages" /> : null}
      {items?.status === "error" ? (
        <div className="card card-pad">
          <ErrorState
            title="Unread project messages could not be loaded"
            text="Supabase did not return the message read receipts for this account."
          />
        </div>
      ) : null}
      {items?.status === "ready" && items.namesError ? (
        <p className="form-banner">
          Project names could not be loaded. Unread messages stay listed below. This is not an empty inbox.
        </p>
      ) : null}
      {items?.status === "ready" && items.truncated ? (
        <p className="limit-note">
          This count covers the latest {UNREAD_MESSAGE_LIMIT} messages from other people. Older messages are not
          included, so the count can be lower than the full history.
        </p>
      ) : null}
      {items?.status === "ready" && items.groups.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={items.truncated ? "No unread messages in the latest 300" : "No unread project messages"}
            text={
              items.truncated
                ? "Older messages were not checked. This is not a complete all-time inbox."
                : "When someone else sends a project message you have not opened, it will appear here."
            }
          />
        </div>
      ) : null}
      {items?.status === "ready" && items.groups.length > 0 ? (
        <ul className="plain-list notice-list">
          {items.groups.map((group) => {
            const label = group.project ? projectName(group.project) : "Project"
            const when = group.latest.createdAt ? formatDateTime(group.latest.createdAt) : ""
            return (
              <li key={group.projectRef}>
                <Link to={projectPath(group.projectRef)}>{label}</Link>
                <p>{preview(group.latest.body)}</p>
                <span>
                  {group.count} unread
                  {group.author ? ` · ${group.author}` : ""}
                  {when ? ` · ${when}` : ""}
                </span>
              </li>
            )
          })}
        </ul>
      ) : null}
      </section>
      <ActivityNotifications />
    </div>
  )
}

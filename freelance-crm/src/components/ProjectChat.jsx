import { useEffect, useRef, useState } from "react"
import { useAuth } from "../context/AuthContext.jsx"
import { loadPeople, refreshUnreadCounts } from "../lib/portalData.js"
import { supabase } from "../lib/supabase.js"
import { formatDateTime, initials } from "../utils/format.js"
import EmptyState from "./EmptyState.jsx"
import ErrorState from "./ErrorState.jsx"
import PrimaryButton from "./PrimaryButton.jsx"
import Skeleton from "./Skeleton.jsx"

export default function ProjectChat({ projectRef }) {
  const { session } = useAuth()
  const userId = session?.user?.id
  const [messages, setMessages] = useState([])
  const [people, setPeople] = useState([])
  const [reads, setReads] = useState([])
  const [draft, setDraft] = useState("")
  const [notice, setNotice] = useState("")
  const [loadError, setLoadError] = useState("")
  const [loading, setLoading] = useState(true)
  const [sending, setSending] = useState(false)
  const [live, setLive] = useState("connecting")
  const endRef = useRef(null)
  const marked = useRef(new Set())

  useEffect(() => {
    if (!supabase || !projectRef) return undefined
    let active = true

    async function load() {
      const [messageResult, readResult] = await Promise.all([
        supabase
          .from("project_messages")
          .select("id, body, created_at, author_id")
          .eq("project_ref", String(projectRef))
          .order("created_at", { ascending: true }),
        supabase
          .from("project_message_reads")
          .select("message_id, user_id, read_at")
          .limit(500),
      ])
      if (!active) return
      if (messageResult.error) {
        setLoadError(
          messageResult.error.code === "PGRST205"
            ? "Project messages are not set up yet. Run supabase/auth_access.sql, then supabase/client_portal.sql."
            : "This account cannot read the conversation for this project.",
        )
        setMessages([])
      } else {
        setLoadError("")
        setMessages(messageResult.data ?? [])
      }
      if (!readResult.error) {
        const ids = new Set((messageResult.data ?? []).map((item) => item.id))
        setReads((readResult.data ?? []).filter((item) => ids.has(item.message_id)))
      }
      setLoading(false)
    }

    load()
    const channel = supabase
      .channel(`project-chat-${projectRef}`)
      .on(
        "postgres_changes",
        { event: "INSERT", schema: "public", table: "project_messages", filter: `project_ref=eq.${projectRef}` },
        (payload) => {
          const row = payload.new
          if (!row?.id) return
          setMessages((current) => (current.some((item) => item.id === row.id) ? current : [...current, row]))
        },
      )
      .on(
        "postgres_changes",
        { event: "INSERT", schema: "public", table: "project_message_reads" },
        (payload) => {
          const row = payload.new
          if (!row?.message_id) return
          setReads((current) =>
            current.some((item) => item.message_id === row.message_id && item.user_id === row.user_id)
              ? current
              : [...current, row],
          )
        },
      )
      .subscribe((status) => {
        if (active) setLive(status)
      })

    const timer = setInterval(load, 12000)
    return () => {
      active = false
      clearInterval(timer)
      supabase.removeChannel(channel)
    }
  }, [projectRef])

  useEffect(() => {
    const ids = messages.map((item) => item.author_id)
    loadPeople(ids).then(setPeople)
  }, [messages])

  useEffect(() => {
    if (typeof endRef.current?.scrollIntoView === "function") {
      endRef.current.scrollIntoView({ block: "end" })
    }
  }, [messages.length])

  useEffect(() => {
    if (!supabase || !userId) return undefined
    const pending = messages.filter((item) => item.author_id !== userId && !marked.current.has(item.id))
    if (pending.length === 0) return undefined
    pending.forEach((item) => marked.current.add(item.id))
    supabase
      .from("project_message_reads")
      .upsert(
        pending.map((item) => ({ message_id: item.id, user_id: userId })),
        { onConflict: "message_id,user_id", ignoreDuplicates: true },
      )
      .then(({ error }) => {
        if (error) {
          pending.forEach((item) => marked.current.delete(item.id))
          return
        }
        refreshUnreadCounts()
      })
    return undefined
  }, [messages, userId])

  async function send(event) {
    event.preventDefault()
    const body = draft.trim()
    if (!body || !supabase || !projectRef || sending) return
    setSending(true)
    const { data, error } = await supabase
      .from("project_messages")
      .insert({ project_ref: String(projectRef), body })
      .select("id, body, created_at, author_id")
      .single()
    setSending(false)
    if (error) {
      setNotice("The message was not sent. Only an admin, or a client or developer granted this project, can write in it.")
      return
    }
    setDraft("")
    setNotice("")
    if (data) setMessages((current) => (current.some((item) => item.id === data.id) ? current : [...current, data]))
  }

  function nameFor(authorId) {
    const person = people.find((item) => item.id === authorId)
    if (authorId === userId) return "You"
    return person?.full_name || person?.email || "Project member"
  }

  const composerDisabled = Boolean(loadError) || sending

  return (
    <section className="chat-shell card">
      <header className="chat-head">
        <div>
          <h2>Project conversation</h2>
          <p>{live === "SUBSCRIBED" ? "Live" : "Messages are saved. This view refreshes every few seconds."}</p>
        </div>
      </header>
      {notice ? <p className="form-banner" role="alert">{notice}</p> : null}
      <div className="chat-log" aria-live="polite">
        {loading ? (
          <div className="messaging-status">
            <Skeleton label="Loading messages" />
            <p>Loading messages…</p>
          </div>
        ) : null}
        {!loading && loadError ? (
          <ErrorState title="Conversation unavailable" text={loadError} />
        ) : null}
        {!loading && !loadError && messages.length === 0 ? (
          <EmptyState
            title="No messages yet"
            text="Messages sent here stay in this project’s conversation."
          />
        ) : null}
        {!loading && !loadError
          ? messages.map((item) => {
              const mine = item.author_id === userId
              const seen = reads.some((read) => read.message_id === item.id && read.user_id !== item.author_id)
              return (
                <article key={item.id} className={mine ? "bubble mine" : "bubble"}>
                  <span className="avatar" aria-hidden="true">{initials(nameFor(item.author_id))}</span>
                  <div>
                    <header>
                      <strong>{nameFor(item.author_id)}</strong>
                      <time dateTime={item.created_at}>{item.created_at ? formatDateTime(item.created_at) : ""}</time>
                    </header>
                    <p>{item.body}</p>
                    {mine ? <small>{seen ? "Read" : "Sent"}</small> : null}
                  </div>
                </article>
              )
            })
          : null}
        <div ref={endRef} />
      </div>
      <form className="chat-composer" onSubmit={send}>
        <label className="sr-only" htmlFor={`chat-${projectRef}`}>
          Message
        </label>
        <textarea
          id={`chat-${projectRef}`}
          value={draft}
          maxLength={2000}
          placeholder="Write a message"
          disabled={composerDisabled}
          onChange={(event) => setDraft(event.target.value)}
          onKeyDown={(event) => {
            if (event.key === "Enter" && !event.shiftKey) {
              event.preventDefault()
              event.currentTarget.form?.requestSubmit()
            }
          }}
        />
        <PrimaryButton type="submit" loading={sending} disabled={composerDisabled || !draft.trim()}>
          {sending ? "Sending…" : "Send"}
        </PrimaryButton>
      </form>
    </section>
  )
}

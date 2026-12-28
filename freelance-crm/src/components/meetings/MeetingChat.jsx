import { useEffect, useRef, useState } from "react"
import Button from "../Button.jsx"
import { createMessageNonce, loadInbox, loadMessages, sendMessage } from "../../lib/messagingApi.js"

export default function MeetingChat({ conversationId, userId, onCount }) {
  const [conversation, setConversation] = useState(null)
  const [messages, setMessages] = useState([])
  const [draft, setDraft] = useState("")
  const [error, setError] = useState("")
  const [status, setStatus] = useState("loading")
  const onCountRef = useRef(onCount)
  useEffect(() => {
    onCountRef.current = onCount
  }, [onCount])

  useEffect(() => {
    let cancelled = false
    async function load() {
      if (!conversationId) {
        setStatus("error")
        setError("Conversation chat is not available.")
        return
      }
      const inbox = await loadInbox()
      const match = (inbox.rows || []).find((row) => row.conversation_id === conversationId)
      if (cancelled) return
      if (!match) {
        setStatus("error")
        setError("Conversation chat is not available.")
        return
      }
      setConversation(match)
      const result = await loadMessages(conversationId)
      if (cancelled) return
      if (!result.ok) {
        setStatus("error")
        setError(result.message)
        return
      }
      setMessages(result.rows)
      setStatus("ready")
      onCountRef.current?.(result.rows.length)
    }
    load()
    const timer = window.setInterval(load, 4000)
    return () => {
      cancelled = true
      window.clearInterval(timer)
    }
  }, [conversationId])

  async function submit(event) {
    event.preventDefault()
    const body = draft.trim()
    if (!conversation || !body) return
    const result = await sendMessage({
      conversation,
      body,
      replyToId: null,
      nonce: createMessageNonce(),
    })
    if (!result.ok) {
      setError(result.message)
      return
    }
    setDraft("")
    const refreshed = await loadMessages(conversationId)
    if (refreshed.ok) {
      setMessages(refreshed.rows)
      onCountRef.current?.(refreshed.rows.length)
    }
  }

  return (
    <section className="meeting-chat" aria-label="Conversation chat">
      <header className="meeting-panel-head">
        <h3>Chat</h3>
        <p>Messages stay in the associated conversation.</p>
      </header>
      {status === "loading" ? <p role="status">Loading messages…</p> : null}
      {error ? <p role="alert">{error}</p> : null}
      <div className="meeting-chat-log">
        {status === "ready" && messages.length === 0 ? <p>No messages in this conversation yet.</p> : null}
        {messages.map((item, index) => {
          const previous = messages[index - 1]
          const grouped = Boolean(previous && previous.author_id === item.author_id && !item.reply_to_id)
          return (
            <article key={item.id} className={`${item.author_id === userId ? "bubble mine" : "bubble"}${grouped ? " is-grouped" : ""}`}>
              {grouped ? null : (
                <header>
                  <strong>{item.author_id === userId ? "You" : (item.author_name || "Participant")}</strong>
                  {item.created_at ? <time dateTime={item.created_at}>{new Date(item.created_at).toLocaleTimeString()}</time> : null}
                </header>
              )}
              <p>{item.deleted_at ? "This message was deleted." : item.body}</p>
            </article>
          )
        })}
      </div>
      <form className="meeting-chat-composer" onSubmit={submit}>
        <label className="sr-only" htmlFor="meeting-chat-draft">Message</label>
        <textarea
          id="meeting-chat-draft"
          value={draft}
          maxLength={2000}
          onChange={(event) => setDraft(event.target.value)}
        />
        <Button type="submit" size="sm">Send</Button>
      </form>
    </section>
  )
}

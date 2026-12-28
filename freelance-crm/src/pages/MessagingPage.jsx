import MessagingWorkspace from "../components/messaging/MessagingWorkspace.jsx"
import PageHeader from "../components/PageHeader.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function MessagingPage({ eyebrow = "Communication" }) {
  usePageTitle("Messages")
  return (
    <>
      <PageHeader eyebrow={eyebrow} title="Messages" description="Project conversations, direct messages, and authorized groups." />
      <MessagingWorkspace />
    </>
  )
}

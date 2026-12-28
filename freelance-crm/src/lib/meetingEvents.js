export function requestMeetingStart(detail) {
  window.dispatchEvent(new CustomEvent("crm-meeting-start", { detail }))
}

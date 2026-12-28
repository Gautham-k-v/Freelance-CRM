const ALLOWED_KEYS = [
  "public_title",
  "public_status",
  "progress",
  "deadline",
  "milestones",
  "updates",
  "last_public_update_at",
]

export function publicTrackingProjection(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) return null
  const projection = {}
  for (const key of ALLOWED_KEYS) {
    projection[key] = value[key] ?? null
  }
  projection.milestones = Array.isArray(value.milestones) ? value.milestones.map((item) => ({
    public_title: item?.public_title ?? "",
    status: item?.status ?? null,
  })) : []
  projection.updates = Array.isArray(value.updates) ? value.updates.map((item) => ({
    public_body: item?.public_body ?? "",
    created_at: item?.created_at ?? null,
  })) : []
  return projection
}

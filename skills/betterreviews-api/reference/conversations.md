# Conversations API

Conversations are the AI-guided chat sessions that produce reviews. The API exposes aggregate funnel stats — read-only, aggregate-only, scoped to your store.

For per-conversation details (messages, drafts), see the moderation-side `GET /api/v1/reviews/:id/transcript` in [reviews.md](reviews.md). There is no list-all-conversations endpoint on the public API today.

## Conversation Funnel Stats

**`GET /api/v1/conversations/stats`**

Aggregate counts for the AI review-chat funnel over a date window. Returns engagement buckets (no_show / one_and_done / mid_flow / completed / long / failed) and counts by origin (email / widget / api / playground). Pair `origin=email` with the bucket counts to diagnose email-driven chat friction (e.g. "email-driven no-shows").

**Query params (all optional):**

| Param | Type | Description |
|-------|------|-------------|
| `from` | ISO8601 date | Window start (filters `started_at`). Defaults to 30 days ago. |
| `to` | ISO8601 date | Window end (inclusive). Defaults to today. |
| `origin` | enum | One of `email`, `widget`, `api`, `playground`. Invalid values silently dropped. |
| `engagement_bucket` | enum | One of `no_show`, `one_and_done`, `mid_flow`, `completed`, `long`, `failed`. Invalid values silently dropped. |
| `has_initial_draft` | `true` | Filter to conversations where the AI produced an initial draft. |
| `has_final_draft` | `true` | Filter to conversations where the shopper submitted (final draft saved). |
| `has_support_request` | `true` | Conversations with a support request: the shopper sent the contact form, or (from 2026-11-17) ignored the support offer and left; the second kind is recorded shortly after the customer goes quiet. Requests over the store's daily support-email limit, which were not emailed to you, are not counted. |

**Window cap:** `(to − from) > 90` days returns `422 window_too_large`. `from > to` returns `422 invalid_window`.

**Example:**
```bash
curl "https://api.betterreviews.app/api/v1/conversations/stats?origin=email&from=2026-04-01" \
  -H "X-API-Key: YOUR_API_KEY"
```

**Response (200):**
```json
{
  "store_id": 123,
  "window": {"from": "2026-04-01", "to": "2026-04-26", "days": 25},
  "filters_applied": {
    "origin": "email",
    "engagement_bucket": null,
    "has_initial_draft": null,
    "has_final_draft": null,
    "has_support_request": null
  },
  "totals": {"all_in_window": 1234, "matching_filters": 456},
  "engagement_buckets": {
    "no_show": 12,
    "one_and_done": 34,
    "mid_flow": 56,
    "completed": 200,
    "long": 78,
    "failed": 12
  },
  "engagement_buckets_pct": {
    "no_show_pct": 3.16,
    "one_and_done_pct": 8.95,
    "mid_flow_pct": 14.74,
    "completed_pct": 52.63,
    "long_pct": 20.53,
    "failed_pct": 3.16
  },
  "by_origin": {"email": 200, "widget": 100, "api": 0, "playground": 0},
  "by_origin_pct": {
    "email_pct": 66.67,
    "widget_pct": 33.33,
    "api_pct": 0.0,
    "playground_pct": 0.0
  }
}
```

**Engagement bucket definitions:**

| Bucket | Definition |
|--------|------------|
| `no_show` | Active or abandoned status with **0 user messages** — chat opened, never typed. |
| `one_and_done` | 1 user message — typed once, dropped off. |
| `mid_flow` | 2–7 user messages — engaged but didn't reach the end. |
| `completed` | Status is `completed`, regardless of message count. |
| `long` | 8+ user messages without `completed`/`failed` status — long but inconclusive. |
| `failed` | Status is `failed` (LLM/system error). |

**Origin definitions:**

| Origin | Source |
|--------|--------|
| `email` | Conversation linked to a `review_request` (shopper clicked an email link). |
| `widget` | Storefront widget (`channel = "review"`, no email link). |
| `api` | Direct chat API call (`channel = "chat"`, no email link). |
| `playground` | Internal merchant-side preview conversations. On the **Free** plan these draw from the same lifetime pool of 50 AI credits (1 per chat) as shopper-facing conversations — playground and storefront share one counter. On a paid plan they are unlimited and never billable. |

**Notes:**
- The `engagement_buckets` aggregation excludes the `engagement_bucket` filter from its own GROUP BY so pill counts stay stable when a bucket is selected.
- Same for `by_origin` and the `origin` filter.
- `totals.all_in_window` is store + window only (no other filters); `totals.matching_filters` reflects all filter axes.
- `*_pct` values are clamped to `[0.0, 100.0]` and `null` when the denominator (sum of bucket values, or sum of origin values — NOT `totals.matching_filters`) is zero.
- Pcts ship in a sibling block (not inline next to counts) so the slack-bot voice validator can recognize them by leaf-key suffix without parent-path awareness — bucket and origin names alone (`no_show`, `email`, etc.) collide with the count blocks' leaf names. The `_pct` suffix on every leaf key is the disambiguator. This convention diverges from the email funnel where pcts ship inline (`opened` / `open_rate_pct` are different names so no collision exists there).
- Aggregate-only response — no per-row PII surfaces.

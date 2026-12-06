# Review Requests API

Review requests generate unique links (hub URLs) that you share with customers. Each link takes the customer to a page showing their products where they can leave AI-guided reviews.

## Create Review Request

**`POST /api/v1/review-requests/send`**

Creates a review request for a customer and returns a hub URL you can share.

**Request:**
```json
{
  "email": "customer@example.com",
  "customer_name": "Jane Doe",
  "product_ids": ["shopify-7125386199075", "shopify-7125386199076"],
  "order_id": "ORD-1234",
  "fulfillment_id": "shopify-F-123",
  "delay_days": 0,
  "skip_email": true
}
```

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `email` | string | Yes | Customer email (encrypted at rest, used for dedup) |
| `customer_name` | string | No | Customer name (encrypted at rest) |
| `product_ids` | string[] | No | Shopify product IDs to review (format: `shopify-{id}`). A Shopify GID (`gid://shopify/Product/{id}`) is accepted and stored as the bare `{id}`. |
| `order_id` | string | No (required when the store has `firm_review_window` on) | Order reference (auto-generated if omitted). A Shopify GID (`gid://shopify/Order/{id}`) is accepted and stored as the bare `{id}`, so the same order sent in either form is recognised as a duplicate. |
| `fulfillment_id` | string | No | Shopify fulfillment ID. Populated on requests created by the `fulfilled` or `delivered` trigger (one per physical shipment; the customer is still emailed at most once per order — a later shipment is skipped with no request created, or, if its request was already queued, cancelled `order_already_requested`). Null for order-level triggers (`created`/`paid`) and admin manual sends. |
| `delay_days` | integer | No | Days before email is sent (default: 7, use 0 for immediate) |
| `skip_email` | boolean | No | If `true`, creates the request without scheduling an email. You get the `hub_url` to share manually. Status is set to `"manual"` instead of `"scheduled"`. The request still counts as this order's review request: BetterReviews won't send its own automatic email for the same `order_id` and customer email — a later automatic request is skipped, or cancelled `order_already_requested` if one was already queued. Pass the Shopify `order_id` so the match works. |

**Response (201):**
```json
{
  "ok": true,
  "request_id": 456,
  "status": "manual",
  "scheduled_at": "2026-03-27T14:00:00Z",
  "hub_url": "https://api.betterreviews.app/review/hub?token=FUVShQisHmTj..."
}
```

**Status values (POST response):** `"scheduled"` or `"manual"`. A request that our consent gate would skip (status `"skipped"`) is no longer returned as a 201: since 2026-11-28 it is `422 not_sent` with no `hub_url`, so you never hand out a link nothing will be sent for. The skipped row is kept for audit.

**Errors:**
- `422 invalid_email` — Email format is invalid
- `422 not_sent` — The request was refused (e.g. the customer has unsubscribed from this store's emails), or it was created as `"skipped"` by the consent gate. The body is always exactly `{"error": "not_sent"}` and carries no `hub_url`.
- `409 duplicate_request` — Active request already exists. For `fulfilled` and `delivered` triggers, dedup is keyed on (store, `fulfillment_id`) — one request per physical shipment. For `created` and `paid` triggers, dedup is keyed on (store, `order_id`, email).
- `409 review_window_closed` — The store has `firm_review_window` on and this order's review window has closed (first review email + `request_token_expiry_days`). No new request can be created for the order.
- `422 order_id_required` — The store has `firm_review_window` on, which needs an `order_id` to key the deadline on.
- `409 collection_disabled` — The store is not accepting reviews: review collection has not been switched on (or the app is uninstalled or frozen). Turn review collection on in the dashboard, then retry. This is a `409`, not a `402` — it is never a billing error, and it applies on every plan including Free.
- `429 rate_limited` — Too many manual review requests. The limit is **600 sends per store per hour**; calls with `skip_email: true` (which mint a request row and a hub link but send no email) are metered separately on a much looser limit. Both limits are shared with team invitations sent from the admin (**Invite a customer**: email invitations count toward the 600/hour, review links toward the looser one). It is a flood brake for bulk backfills, not a plan quota — retry after the hour window.

## List Review Requests

**`GET /api/v1/review-requests`**

Returns the 50 most recent review requests for your store.

**Response (200):**
```json
{
  "requests": [
    {
      "id": 456,
      "order_id": "ORD-1234",
      "order_label": "ORD-1234",
      "customer_name": "Jane Doe",
      "customer_email_masked": "j••@example.com",
      "product_ids": ["shopify-7125386199075"],
      "product_titles": ["Example T-Shirt"],
      "products_summary": "Example T-Shirt",
      "product_count": 1,
      "redeemed_count": 0,
      "status": "scheduled",
      "status_label": "Scheduled for Apr 22",
      "transport": "email",
      "trigger_type": "fulfilled",
      "fulfillment_id": null,
      "ordered_at": "2026-04-20T12:00:00Z",
      "scheduled_at": "2026-04-22T14:00:00Z",
      "sent_at": null,
      "opened_at": null,
      "clicked_at": null,
      "cancelled_reason": null,
      "marketing_state_at_creation": "SUBSCRIBED",
      "inserted_at": "2026-03-27T14:00:00Z",
      "can_cancel": true
    }
  ],
  "total": 1,
  "limit": 20,
  "offset": 0
}
```

**Query params (all optional):**

| Param | Description |
|-------|-------------|
| `status` | Exact status, or `in_flight` for pending pipeline rows |
| `q` | Email (exact match) or order_id substring |
| `from`, `to` | `YYYY-MM-DD` date window on order/insert date |
| `limit` | Page size (default 20, max 100) |
| `offset` | Pagination offset |
| `sort` | `newest` (default) or `oldest` |

**Status values:**
- `"pending"` — Default state for freshly-created rows before scheduling resolves. Rarely seen in responses.
- `"scheduled"` — Waiting to be sent at `scheduled_at`. A request can stay `"scheduled"` past `scheduled_at` while sending is paused, a sending limit is reached, or an email-provider error on our side is being retried; `scheduled_at` keeps the original send time. A request still unsent 14 days after `scheduled_at` is cancelled `age_guard_14d`.
- `"claimed"` — Transient: scheduler has selected the row and is inserting it into the email queue. Typically lasts a few hundred milliseconds; never longer than 5 min before the system reverts to `"scheduled"`.
- `"enqueued"` — Transient: email job is in the queue, waiting for its send slot and the email provider's confirmation. Sends are spaced evenly through each 15-minute scheduling round, so this usually lasts up to about 15 min. If the send job is lost, the system reverts the request to `"scheduled"` after 25 min.
- `"sent"` — The request went out. With `transport: "email"` the email was accepted by the provider and `resend_message_id` is populated. With `transport: "klaviyo"` (stores that let Klaviyo send their review requests) it means a `BetterReviews - Review Request Eligible` event was accepted by the store's Klaviyo account — the merchant's Klaviyo flow sends the actual email, so there is no `resend_message_id` and no open/click/bounce tracking; `status_label` reads "Sent via Klaviyo".

`transport` is `"email"` (BetterReviews sent it) or `"klaviyo"` (handed to the store's Klaviyo). It is stamped when the request is picked up for sending; rows that have not been picked up yet read `"email"`. One request per order still holds across both — an order handed to Klaviyo is never also emailed, and vice versa.
- `"manual"` — Created with `skip_email: true`, or by a team **Get review link** invitation from the admin (`status_label` "Review link created"). No email scheduled, and no automatic request (BetterReviews email or Klaviyo event) is sent for the same order and customer. Team invitations record the customer's Shopify marketing state (`marketing_state_at_creation`) and how they were sent (`origin`: `"team_email"` or `"team_link"`; `null` for automatic and API requests).
- `"cancelled"` — Cancelled by merchant, by an unsubscribe/bounce webhook, by the system, or because the email provider rejected the customer's address. A rate limit or an error on our side does not cancel a request — it goes back to `"scheduled"` and is retried later (until the 14-day limit above). See `cancelled_reason` for attribution.
- `"skipped"` — Consent-denied (customer lacks Shopify marketing consent) or past-due at creation (trigger event's send window already closed). Held for audit only — no email sent, and the token will not authorize a public submission.
- `"awaiting_delivery"` — Placeholder for the `delivered` trigger while BetterReviews waits for Shopify's carrier-delivery confirmation. One row per physical fulfillment (split shipments produce multiple awaiting rows, each keyed by its own `fulfillment_id`). Promotes to `"scheduled"` when the delivered event arrives for the matching `fulfillment_id`, OR when the `review_request_delivery_fallback_days` timer expires. Token does **not** authorize public submission until promotion; tokens rotate on promotion.

**Signals we respect when scheduling:** When the upstream Gadget payload includes `marketing_state`, we enforce Shopify's marketing-consent enum. A value other than `"SUBSCRIBED"` (including `null` when a trigger is supplied) returns the row with `status: "skipped"` instead of `"scheduled"`. The explicit-no states (`UNSUBSCRIBED`, `REDACTED`, `INVALID`) are always skipped for any email we send. The one exception is a team **Get review link** invitation from the admin: we send nothing, so a customer who opted out of email can still be given a link (the merchant shares it); `REDACTED` and erased customers are still refused.

**Manual only:** when the store's `automatic_requests` setting is `false` ("Only when my team invites a customer"), no order event creates a request; queued automatic requests were cancelled `automatic_off` when it was switched. Requests created through this API carry no trigger and keep working.

**Delivered trigger lifecycle:** Stores with `review_request_trigger = "delivered"` first create an `"awaiting_delivery"` row on each physical fulfillment, keyed by `fulfillment_id`. Two paths promote it to `"scheduled"`: (1) a delivered event from Shopify's carrier webhook for the matching `fulfillment_id`, or (2) the `DeliveryFallbackWorker` cron (every 30 min) when the fallback deadline passes. Tokens rotate on either promotion path.

## Cancel Review Request

**`DELETE /api/v1/review-requests/:id`**

Cancels a scheduled or manual review request. The hub URL stops working.

**Response (200):**
```json
{"ok": true}
```

**Errors:**
- `404 not_found` — Request doesn't exist or belongs to another store
- `400 already_cancelled` — Already cancelled

## Email Funnel Stats

**`GET /api/v1/email-requests/stats`**

Aggregate counts and rates for the outbound email review-request funnel: sent, opened, clicked, bounced, complained, plus per-trigger breakdown, cancellation reasons, suppressions, and conversion (sent → started chat → submitted review; a simple-form or other verified submit with no chat counts as both started and submitted — the key names stay `started_chat` / `submitted_review`). Read-only — no mutation surface. Aggregate-only — no per-row data.

**Klaviyo-sent requests:** the `delivery` block and every per-dimension delivery breakdown count BetterReviews emails only (`transport: "email"`) — requests handed to the store's Klaviyo have no open/click/bounce signal here. The `conversion` blocks count every request that went out, Klaviyo hand-offs included, so `conversion.sent` can exceed `delivery.sent`.

**Query params (all optional):**

| Param | Type | Description |
|-------|------|-------------|
| `from` | ISO8601 date | Window start. Defaults to 30 days ago. Applied to `sent_at` for delivery aggregates and to `cancelled_at` for cancelled aggregates. |
| `to` | ISO8601 date | Window end (inclusive). Defaults to today. |
| `trigger_type` | enum | One of `created`, `paid`, `fulfilled`, `delivered`. Invalid values silently dropped. |

**Window cap:** `(to − from) > 90` days returns `422 window_too_large`. `from > to` returns `422 invalid_window`.

**Example:**
```bash
curl "https://api.betterreviews.app/api/v1/email-requests/stats?from=2026-04-01&trigger_type=delivered" \
  -H "X-API-Key: YOUR_API_KEY"
```

**Response (200):**
```json
{
  "store_id": 123,
  "window": {"from": "2026-04-01", "to": "2026-04-26", "days": 25},
  "filters_applied": {"trigger_type": "delivered"},
  "delivery": {
    "sent": 1234,
    "opened": 600, "open_rate_pct": 48.62,
    "clicked": 320, "click_rate_pct": 25.93,
    "bounced": 12, "bounce_rate_pct": 0.97,
    "complained": 1, "complaint_rate_pct": 0.08
  },
  "cancelled": {
    "total": 45,
    "by_reason": {"suppressed": 22, "age_guard_14d": 18, "manual": 5},
    "by_reason_annotated": [
      {"reason": "suppressed", "label": "Customer can't receive emails", "count": 22},
      {"reason": "age_guard_14d", "label": "Order too old to send", "count": 18},
      {"reason": "manual", "label": null, "count": 5}
    ]
  },
  "suppressions_added_in_window": 22,
  "by_trigger": {
    "created":   {"sent": 100, "opened": 40, "clicked": 18, "bounced": 1, "complained": 0},
    "paid":      {"sent": 200, "opened": 80, "clicked": 40, "bounced": 2, "complained": 0},
    "fulfilled": {"sent": 500, "opened": 240, "clicked": 130, "bounced": 5, "complained": 1},
    "delivered": {"sent": 434, "opened": 240, "clicked": 132, "bounced": 4, "complained": 0}
  },
  "conversion": {
    "sent": 1234,
    "started_chat": 234, "started_chat_pct": 18.96,
    "submitted_review": 78, "submitted_review_pct": 6.32
  }
}
```

**Notes:**
- `*_pct` values are clamped to `[0.0, 100.0]` and `null` when the denominator (`sent`) is zero.
- `started_chat` / `submitted_review` count each review request at most once — two conversations on one request count as 1. Despite the key names, both also count a request with a simple-form or other verified submit (a request with at least one redeemed product), since those reviews have no conversation.
- `by_trigger` always emits all four trigger keys with zero objects when no rows match — callers don't need to handle absent triggers as a special case.
- Cancelled aggregate window pivots on `cancelled_at`, not `sent_at` (cancelled rows have `sent_at = null`).
- `by_reason_annotated` carries the merchant-facing label for each reason atom, sorted by descending count. Entries with `label: null` are internal reasons not surfaced in merchant UI — filter or bucket them as needed. The full taxonomy is reproduced below.
- `suppressions_added_in_window` counts NEW suppression-list entries created in the window (not currently-active total). It's a "growth" signal.

### Cancel-reason taxonomy

`by_reason` keys come from a fixed enum on `review_requests.cancelled_reason`. The annotated form maps each to either a merchant-facing label or `null` (internal).

**Merchant-facing reasons (`label != null`):**

| `reason` atom | Label |
|---|---|
| `age_guard_14d` | `Order too old to send` |
| `cap_expired` | `Order too old to send` (ask engine: the send would have passed the hard limit — 45 days after delivery or 90 days after the order; or, with `firm_review_window` on, the order's review window had already closed) |
| `missed_window` | `Order too old to send` (ask engine: more than 24 hours past its send date when sending resumed, so it was cancelled instead of sent late) |
| `paused` | `Collection paused` (older rows only: since 2026-10-29 a request that comes due while sending is paused waits and goes out when sending resumes, instead of being cancelled) |
| `collection_disabled` | `Collection paused` |
| `bounced` | `Email bounced` |
| `complained` | `Customer complained` |
| `unsubscribed` | `Customer unsubscribed` |
| `consent_gate_tightened` | `Marketing consent now required` (merchant switched on "require marketing consent"; in-flight requests for customers who hadn't subscribed were cancelled) |
| `promotional_content_detected` | `Email template contained promotional content` (the pre-send scan found promotional content in the email, so it was not sent) |
| `order_already_requested` | `Duplicate request — already sent` (this customer was already emailed for this order, so the already-queued request for a later shipment — e.g. the second box of a split order — was cancelled instead of sent; a shipment that arrives after the email went out never creates a request and so never appears here). Also used when you already created a `skip_email` request for the same order and customer — you are sending that link yourself, so our automatic email is cancelled |
| `customer_already_reviewed` | `Customer already reviewed` (just before sending, the customer already had a BetterReviews review — submitted through BetterReviews, not imported, and not rejected — for every product in that email, or had already reviewed them through this same link, so the email was not sent. If only some of the products were reviewed, the email still goes out and the review page skips the ones already done. If the check itself fails, the email is sent). Added 2026-11-07 |
| `cadence_merged` | `Combined into another email` (the customer had several requests due at once; this one's products were folded into that customer's other due request — one email, up to 4 products — so the products were still asked about. Per-person cadence, rolling out gradually) |
| `cadence_deferral_expired` | `Customer emailed recently — skipped` (the customer got a review request from this store in the last 30 days, and waiting the window out would have asked more than ~45 days after purchase, so this request was not sent) |
| `suppressed` | `Customer can't receive emails` (umbrella fallback for pre-2026-05-22 rows when the bounce/complaint/unsubscribe split wasn't yet recorded; new rows write the specific atom) |
| `automatic_off` | `Automatic requests turned off` (the store switched to "Only when my team invites a customer", so this queued automatic request was cancelled; emails already sent, review links, team invitations and API requests are not affected). Added 2026-11-28 |
| `provider_rejected` | `Email address rejected` (the email provider refused the customer's address — for example the mailbox does not exist or the address is malformed — or kept refusing this one email without naming the cause while the store's other emails went out; a refusal that hits every email of a store is treated as an error on our side and never cancels). Added 2026-10-29 |

**Internal-only reasons (`label: null`, do not surface in merchant UI):**

| `reason` atom | Meaning |
|---|---|
| `ops_rollback` | Admin paused a warmup mid-flight |
| `missing_identity` | Scheduler regression — corrupted job args (pages ops) |
| `no_warmup_state` | Fail-closed default for unprovisioned merchants |
| `manual` | Direct operator action (support cancellation) OR merchant-initiated trigger change via the Collect dashboard (PR4b cascade). A dedicated `trigger_changed` enum value is reserved for a future split that will distinguish the two. |
| `send_failed` | Older rows only: an email-provider error after retries ran out. Since 2026-10-29 no request is cancelled for a rate limit or an error on our side — it is retried later (backing off from 1 hour up to 6 hours between tries); a refused address is `provider_rejected` |
| `item_kind_excluded` | Every product in the request was a digital, gift-card or subscription-renewal line, so it was not sent |
| `gid_duplicate` | One-off data repair cancelled the unsent one of two requests for the same order and customer (one stored with Shopify GID ids, the other with bare ids), so the customer is not emailed twice |

Two additional merchant-facing labels are reserved for future cancel causes (`Trigger changed — order no longer matched`, `Delay changed — order rescheduled`) — they don't currently appear in `by_reason` but the canonical label list is exposed via `PPO.Reviews.CancelReason.all_labels/0` so admin UI legends can ship the full set.

## Hub URL Behavior

- Each `hub_url` is unique per customer per request
- Valid for **90 days** after creation by default (`request_token_expiry_days`); with `firm_review_window` on, valid until the order's deadline (that many days after the first review email for the order), never extended
- Shows all products from the `product_ids` array
- Customer can review each product via AI chat or classic form
- If expired, the customer sees a "Link Expired" page with option to request a fresh link (valid for the full period again). The page names the masked address the one email goes to. For a team review link whose customer opted out of email (Shopify `UNSUBSCRIBED`, or unsubscribed from this store), that click sends one link-only email at the customer's own request and is recorded on the request; it never re-subscribes them. It is never sent for `REDACTED` or `INVALID` (undeliverable) customers, or after a bounce or complaint. With `firm_review_window` on and the order's window closed, the page says "This review window has closed" and offers no new link

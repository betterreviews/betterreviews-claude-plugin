# Review Settings API

Configure how your store collects and moderates reviews.

## Get Settings

**`GET /api/v1/store/review-settings`**

**Response (200):**
```json
{
  "settings": {
    "collection_enabled": false,
    "default_experience": "chat",
    "auto_moderation_preset": "manual",
    "review_request_trigger": "fulfilled",
    "review_request_delay_days": 7,
    "review_request_delivery_fallback_days": 14,
    "request_token_expiry_days": 90,
    "firm_review_window": false,
    "digest_enabled": true,
    "digest_recipient_email": null,
    "show_branding": true,
    "ppo_content": {
      "banned_topics": ["price", "promotions", "shipping_delivery", "customer_service", "other_retailers"],
      "banned_terms": [],
      "enabled_widgets": ["features", "top_review", "reviews_summary", "faq", "seo_description"]
    }
  }
}
```

## Update Settings

**`PUT /api/v1/store/review-settings`**

Pass only the settings you want to change. Unspecified settings keep their current values.

**Request:**
```json
{
  "settings": {
    "default_experience": "chat",
    "auto_moderation_preset": "balanced",
    "digest_enabled": true
  }
}
```

**Response (200):**
```json
{"ok": true, "settings": { ... }}
```

### Eight keys are NOT settable via this endpoint

`collection_enabled`, `review_request_trigger`, `review_request_delay_days`, `require_marketing_consent`, `auto_recharge_acknowledged_at`, `auto_recharge_acknowledged_by`, `verification_gate_disabled` and `review_request_transport` are rejected with HTTP 422 `error: "unknown_settings_key"`.

The first four trigger cohort cascades (Shopify pagination, audit, warmup provisioning, consent-gate cancellation) that need the dry-run-confirm flow the embedded admin extension owns. `auto_recharge_acknowledged_at` and `auto_recharge_acknowledged_by` are **server-stamped forensic evidence** that the merchant saw the auto-recharge disclosure before turning collection on — writing them from a client would let the record be pre-seeded or backdated, so they are write-rejected and read-only. `verification_gate_disabled` turns off the fact check that stops unverified AI text reaching the storefront; it is changed only by BetterReviews, with an audit record, never by a settings write. `review_request_transport` is covered below. Trying to set any of the eight returns:

```json
{
  "error": "unknown_settings_key",
  "key": "collection_enabled",
  "message": "`collection_enabled` cannot be set via this endpoint — use the merchant admin UI (or the admin-ext `/api/admin-ext/collection/*` routes if integrating directly)."
}
```

Partner-API integrations that need to flip these keys: route the flip through the admin extension on the merchant's behalf. Reading them via the GET above is fine.

`review_request_transport` (`"email"` default, or `"klaviyo"`) is one of the eight — 422 `unknown_settings_key` on write. It decides whether review requests go out as BetterReviews email or as a Klaviyo event the merchant's flow sends, and can only change through the Klaviyo integration endpoint (`POST /api/v1/integrations/klaviyo/review-request-transport`, internal — used by the merchant admin), which requires a working Klaviyo connection and audits the switch. An unrelated settings PUT leaves it untouched.

`review_summaries_enabled` ("Show AI review summaries") is merchant-admin only: an API key gets 422 `unknown_settings_key` on write, and the GET response omits it. See [reviews.md → AI Review Summaries](reviews.md#ai-review-summaries).

`brand_kit` (the merchant admin's brand kit: logo, colors and font) is merchant-admin only too: an API key gets 422 `unknown_settings_key` on write, and the GET response omits it and the kit logo. The brand-logo upload and delete endpoints (`POST /api/v1/store/upload-brand-logo`, `DELETE /api/v1/store/brand-logo`) return 403 to an API key.

The review widget's rating-icon upload (`POST /api/v1/store/rating-icons`) is merchant-admin only as well: it returns 403 to an API key.

## Support Email List (legacy)

**`GET /api/v1/store/support-emails`** · **`PATCH /api/v1/store/support-emails`** (Read & Write)

A legacy list of up to 3 addresses. Support and moderation notifications now go to the store's **notification recipients** (managed in the BetterReviews admin, see [Email Moderation Settings](#email-moderation-settings-admin-ext)); this list is only a fallback when the store has no active recipient for that kind of notification, and its first entry is the second-choice `Reply-To` on review-request emails after the store's customer email.

`GET` → `{"support_emails": ["help@example.com"], "fallback_email": "owner@example.com"}`. `fallback_email` is the store owner's address, used when no other recipient exists.

`PATCH` body: `{"support_emails": ["help@example.com", "cs@example.com"]}` (a list, or one comma- or newline-separated string). The list **replaces** the old one; order matters (the first entry is the primary). `200 {"ok": true, "support_emails": [...]}`. More than 3 addresses, a malformed address or unsafe characters → `422 {"error": "validation_failed", "details": {...}}`. Sending no `support_emails` clears the list.

## Get Consent-Rate Metric

**`GET /api/admin-ext/collection/consent-metrics`** *(admin-ext, JWT-auth required)*

Returns the cached daily-cron metric of the merchant's recent-customer marketing-consent distribution — used by the **Collect → Emails → Review request → Settings → Audience** UI to render a badge next to the `Require marketing consent` toggle. Computed by `ConsentRateMetricFanOutWorker` at 04:30 UTC daily; queries Shopify's `customers(first: 250, query: "created_at:>=<30d>")` per store and writes the result into `review_settings`. The endpoint NEVER triggers a fresh fetch on read — it returns whatever the daily worker last cached.

**Response (200):**
```json
{
  "consent_rate_pct": 23.5,
  "sample_size": 100,
  "subscribed_count": 24,
  "cached_at": "2026-06-03T04:30:00Z"
}
```

All four fields can be `null` when the worker has not yet populated the cache for the store (brand-new install, worker disabled, prior days of failures). The UI handles null as "no data yet" rather than rendering 0%.

## Setting Reference

| Setting | Type | Default | Description |
|---------|------|---------|-------------|
| `collection_enabled` | boolean | `false` | **Read-only via this PUT (422 on write).** When `true`, the configured Shopify order event automatically creates review requests. Set via the merchant admin UI / admin-ext `/collection/{enable,disable}` only — the cohort cascade requires the dry-run-confirm flow. |
| `automatic_requests` | boolean | `true` | **Read-only via this PUT (422 on write).** "Send review requests": `true` = automatically after each order (the trigger and delay below); `false` = only when the merchant's team invites a customer from the admin. Absent means `true`; GET always returns it. Turning it off stops every automatic request (order webhooks, the collection backfill, the ask engine) and cancels queued automatic requests with `cancelled_reason="automatic_off"`; emails already sent and review links are untouched. Team invitations and `POST /review-requests/send` keep working (collection must stay on). Turning it back on only affects new orders. Changed in the merchant admin only (admin-ext `/collection/automatic-requests`, dry-run count then confirm, audited). |
| `default_experience` | string | `"chat"` | Review UI: `"chat"` (AI-guided conversation) or `"form"` (simple star + text form). |
| `auto_moderation_preset` | string | `"manual"` | Controls automatic review publishing. `"manual"` requires merchant approval for all reviews (a review still pending 14 days after submission publishes automatically, whatever the preset). Other values — `"open"`, `"relaxed"`, `"balanced"`, `"careful"` — publish reviews that score above a preset threshold. Spam, abuse, and complaint reviews are never published by a preset (they still publish automatically after 14 days unless rejected). **Changing this from `"manual"` to a non-manual preset triggers retroactive scoring of the BR-collected (`platform IN ('direct','public')`) pending backlog; imports are excluded.** See [Auto-publish score formula](/docs/infrastructure/auto-publish-score-versions) for how scoring works. |
| `review_request_trigger` | string | `"fulfilled"` | **Read-only via this PUT (422 on write).** Event that starts the send countdown: `"created"`, `"paid"`, `"fulfilled"`, or `"delivered"`. Set via the merchant admin UI / admin-ext `/collection/config-change` only — the cascade (cancel-in-flight vs in-place reschedule) requires the dry-run-confirm flow. |
| `review_request_delay_days` | integer | `7` | **Read-only via this PUT (422 on write).** Days to wait after the trigger event before sending. Set via the merchant admin UI / admin-ext `/collection/config-change` only. |
| `review_request_delivery_fallback_days` | integer | `14` | Only applies when `review_request_trigger = "delivered"`. If no carrier delivery confirmation arrives within this window (measured from fulfillment), BetterReviews sends the email anyway. Range 3–30. Can be overridden per product — see `product_timing_overrides`. |
| `reviewer_location_display` | string | `"state"` | Reviewer location label next to collected reviews: `"off"`, `"state"` (e.g. "from Texas"; outside the US and Canada, the country name) or `"city"` (e.g. "from Austin, Texas" — only for reviews submitted on or after September 25, 2026; older reviews show the state). A missing key means `"state"`. Any other value falls back to `"state"`. The location comes from the order's shipping address, so only reviews collected through BetterReviews from an order carry one — imported reviews never do. See [Key: reviewer_location_display](#key-reviewer_location_display). |
| `widget_default_sort` | string | `"most_relevant"` | The sort the storefront review widget's server-rendered first page is built in: one of `"most_relevant"`, `"most_helpful"`, `"newest"`, `"highest"`, `"lowest"`, `"most_detailed"`, `"featured"`, `"critical_first"`, `"best_media"`. Any other value is stored as `"most_relevant"`. The merchant dashboard's widget editor keeps this in step with the widget's default sort automatically, so you rarely need to set it. The sort label shoppers see still comes from the widget editor's setting: if the two differ, the widget loads page 1 in the editor's sort in the browser (one extra request per product view). Changing the value re-bakes each reviewed product's cached first page, paced at about 3 products a second, so a large catalog takes a few hours. |
| `product_timing_overrides` | object | `{}` | **Not settable via this PUT (operator-configured only).** Per-product override of the delay/fallback timing for long-lead-time products (made-to-order, pre-orders, subscriptions). Maps Shopify product_id → `{ "fallback_days": N }` / `{ "delay_days": N }` (each `1–180`). When a request covers an overridden product, BetterReviews uses the longest matching value instead of the store-wide setting. Contact support to configure (no self-serve UI yet). |
| `ask_engine`, `late_guard`, `ask_budget`, `ask_rules`, `ask_rules_version` | — | absent | **Not settable via this PUT** (ignored if sent). Review-request timing engine. Rules are edited one at a time through [`/api/v1/ask-rules`](ask-rules.md) (version-checked, audited per rule); the engine mode, guard and budget are set by BetterReviews. A settings PUT never changes them. |
| `require_marketing_consent` | boolean | `false` | **Read-only via this PUT (422 on write).** When `true`, review-request emails only go to customers whose Shopify `emailMarketingConsent.marketingState` is `SUBSCRIBED`. When `false` (default for new stores; transactional mode), BetterReviews sends to every non-suppressed customer per the spec's industry-standard treatment of non-promotional post-purchase requests. The legally explicit-no states (`UNSUBSCRIBED` / `REDACTED` / `INVALID`) are hard-skipped regardless of the flag. Flipping `false → true` cancels in-flight non-`SUBSCRIBED` rows with `cancelled_reason="consent_gate_tightened"`. Set via the merchant admin UI / admin-ext `/collection/config-change` only — the cascade + dual audit (`SettingsAuditLog` + `founder_audit_log require_marketing_consent_flipped`) require the dry-run-confirm flow. |
| `ppo_content` | object | all topics banned, no terms, all widgets | Product-page (AI-optimized content) policy: `banned_topics`, `banned_terms`, `enabled_widgets`. GET always returns the effective policy; a PUT replaces the whole object and an invalid one is rejected with `422 invalid_ppo_content`. See [Product-page content policy](#product-page-content-policy-ppo_content). |
| `request_token_expiry_days` | integer | `90` | How long each review-request link stays valid. Range 30–180. With `firm_review_window` on, counted from the first review email of each order. |
| `firm_review_window` | boolean | `false` | One deadline per order: the first review email sent for the order + `request_token_expiry_days`, never extended by a new link or a second email. The deadline is fixed the first time it is needed (a link opened, a resend, a new request, a send); a later change of `request_token_expiry_days` applies to every order whose deadline hasn't been fixed yet (allow up to 5 minutes for a change to reach every server). After it, every link for the order stops working, the hub offers no new link, no further emails go out for the order (`cap_expired`) and `POST /review-requests/send` returns `409 review_window_closed`. While on, that endpoint requires `order_id` (`422 order_id_required`). Applies to past orders as soon as it is turned on. |
| `request_link_only` | boolean | `false` | When `true`, the store only accepts reviews from review-request links: a review submitted from any other route (the storefront "Write a review" button, the floating reviews tab, a product link without a review-request token) is refused, and the storefront hides its "Write a review" buttons. Shoppers who open a review page without a valid, unexpired request see a short notice to use the link in their email. Imported reviews are not affected. Absent means `false`. `"true"`/`"false"` and `1`/`0` are coerced; any other value is stored as `false`. Note: with `collection_enabled` off, no review requests are sent, so turning this on leaves no way for customers to submit a review. |
| `show_edited_badge` | boolean | `false` | When `true`, storefront reviews the customer edited themselves (from their My reviews page or after an update request) show "Edited by the reviewer" (the earlier version is never public). When `false`, no storefront surface shows that a review was edited. Absent means `false`. `"true"`/`"false"` and `1`/`0` are coerced; any other value is stored as `false`. Changing the value re-bakes cached per-product review data, so it can take a few minutes to reach every product page. |
| `show_purchase_month` | boolean | `true` | Whether review cards in the modern review layout (rolling out) may show when the customer bought the product, as a month ("Purchased March 2026") or how long ago ("Purchased 2 months ago"). Only on reviews collected through a review request that were submitted after the shopper terms that disclose it were shown; never on imported reviews. Only the month is used, never the day or time of the order. When `false`, it is left out of every storefront payload. Absent means `true`. `"true"`/`"false"` and `1`/`0` are coerced; any other value is stored as `true`. Once these facts are live on the storefront, changing the value re-bakes cached per-product review data. |
| `show_variant_title` | boolean | `true` | Whether review cards in the modern review layout (rolling out) may show the product option the customer bought, as "Review for <product> – <option>". Same conditions as `show_purchase_month`. When `false`, it is left out of every storefront payload. Absent means `true`; coerced the same way. Once these facts are live on the storefront, changing the value re-bakes cached per-product review data. |
| `send_window_local_start` | integer | `9` | Earliest local hour to send review-request emails (in customer's resolved timezone). Range 0–23. |
| `send_window_local_end` | integer | `21` | Latest local hour (exclusive) to send. Range 1–24. |
| `send_time_strategy` | string | `"even_jitter"` | `"even_jitter"` spreads sends across 9–21 local with deterministic per-row jitter; `"off"` uses legacy time-of-trigger timing (no local-window adjustment). |
| `digest_enabled` | boolean | `true` | When `true`, sends a weekly summary email with review stats to the store owner (only while review collection is on). |
| `digest_recipient_email` | string | `null` | Override email for digest. If null, uses the store owner email. |
| `auto_recharge_enabled` | boolean | `false` | Opt in to Fair auto-recharge. On current plans, once the store passes its monthly AI credits (150 on Good, 1,000 on Better, 3,000 on Studio), BetterReviews adds blocks of 50 AI credits at $25 on Good, or 500 at $50 on Better or $25 on Studio. On legacy metered plans, blocks follow the legacy plan: Starter $25 per 100 credits, Growth $50 per 300, Scale $100 per 1,000. The block tier is **determined by your plan** and cannot be set via this API. Setting to `false` disables auto-recharge and flips `auto_recharge_state` to `"off"`; the store then falls back to the classic review form once the included amount runs out. |
| `monthly_spend_cap_cents` | integer | `20000` | Maximum cents BetterReviews will spend on auto-recharge per billing period. Range 5000 ($50) to 100000 ($1,000). Freely settable inside this range — no Shopify approval. The $1,000 ceiling is approved when the merchant subscribes; the merchant cap is enforced locally. The cap is evaluated **per billing period and resets when the period rolls** — there is no persisted "cap reached" flag to clear. **A value written here is the cap the billing engine enforces, and an invalid value is rejected rather than corrected — see the behaviour-change note below before writing this key.** |
| `auto_recharge_state` | string (read-only) | `"off"` | Server-managed. In practice only two values are emitted: `"off"` and `"active"`. Read-only — flipped by BetterReviews based on settings + billing events. **Do not branch on any other value.** |
| `auto_recharge_acknowledged_at` | string (read-only) | absent | ISO-8601 UTC timestamp, server-stamped when the merchant acknowledged the auto-recharge disclosure while turning review collection on. Absent on stores that never acknowledged. **422 on write.** Not auto-recharge state — nothing branches on it; it is an audit record only. |
| `auto_recharge_acknowledged_by` | string (read-only) | absent | The actor that turned collection on when the acknowledgement was stamped (e.g. `"merchant:12345"`, `"merchant:12345:cutover"`). Server-derived, never accepted from a request body. **422 on write.** |

> **Behaviour change, 2026-08-21 — writes to `monthly_spend_cap_cents` now take effect, and invalid values are rejected instead of silently clamped.** Two changes ship together. Both alter what an existing integration observes; neither is backward-compatible with code that relied on the old behaviour.
>
> 1. **The cap you set through this endpoint is now the cap that is actually billed.** Previously this PUT wrote only the settings key, while both seams that enforce the cap (block reserve and charge submit) read the store's subscription snapshot and ignored it — so for any store with an active subscription, setting `monthly_spend_cap_cents` through the API returned `200` and changed nothing about billing. An explicitly submitted, in-range value now propagates to the enforced cap and applies from the next auto-recharge evaluation. If your integration has been writing this key expecting it to bind, it binds now; if it has been writing it as a cosmetic preference, check the value you send before your next call.
> 2. **Out-of-range or non-integer values return HTTP 422 `error: "invalid_cap"`.** Previously any invalid value was silently replaced with the `20000` default and the request returned `200` — so a caller sending `200000` (above the $1,000 ceiling) had the cap quietly set to $200. The value must now be an **integer between `5000` ($50) and `100000` ($1,000) inclusive**; anything else — a float, a numeric string, `null`, or an out-of-range integer — is rejected. The rejection is pre-flight, so **no part of the settings PUT is applied**: every other key in the same request is left unchanged too. Omit the key entirely to leave the cap as it is.
>
> ```json
> {
>   "error": "invalid_cap",
>   "message": "monthly_spend_cap_cents must be an integer between 5000 ($50) and 100000 ($1,000)"
> }
> ```

> **Note on the deprecated `auto_recharge_state` values `"cap_reached"` and `"shopify_rejected"`**: both were removed on 2026-08-21 and are **no longer emitted by any code path**. Each was a cached copy of a *negative* condition that nothing ever wrote back, so it latched permanently: a store that hit its monthly spend cap once, or had one charge marked failed once, stayed on the non-AI fallback form across billing periods even after the underlying condition cleared. `"shopify_rejected"` was doubly wrong — it was written by a circuit breaker that matched *any* failed charge row, including rows created by BetterReviews' own cap-lowering and period-drift guards, so a merchant who merely lowered their own spend cap was locked out and told "Shopify declined a charge" when Shopify had never been called. Whether a store is currently at its cap is now **derived live** from spend-this-period vs the cap, at the moment it is needed, rather than cached in this field; the Shopify admin surfaces read it as two separate booleans, `cap_reached` and `block_unavailable`, on the internal conversation-usage contract. Callers must not treat any `auto_recharge_state` value as a durable "blocked" state — read `"active"` as "auto-recharge is currently buying blocks" and anything else as "it is not right now". Stores that latched before the removal may still return a stale string until the field is next written. (Legacy `"pending_confirmation"` is likewise unreachable since v3 made auto-recharge enable local-only.)

> **Note on the legacy `pending_overage_tier` key**: pre-v2, merchants picked a tier via this settings key. It has been removed — any PUT containing `pending_overage_tier` returns HTTP 422 with `error: "pending_overage_tier_removed"`. Use `auto_recharge_enabled` instead.

> **Note on promotional content in `email_template.*`**: any text field inside `email_template` (`subject`, `heading`, `body_text`, `button_text`, `footer_text`) that contains promotional phrases (discounts, percent-off offers, dollar-amount offers, coupons, promo codes, referral incentives, free-shipping mentions, loyalty/rewards framing, gift cards, or cross-promo language) is rejected with HTTP 422 `error: "promotional_content_detected"`. Response carries `key` (e.g. `"email_template.body_text"`) and `phrase` (e.g. `"percent off"`) identifying the offending field and pattern. Review-request emails are sent as transactional, post-purchase emails — promotional content would void that classification under CAN-SPAM, PECR, CASL, and GDPR. Use a marketing email platform (Klaviyo, Shopify Email, etc.) for promotional sends. The same gate also fires on `POST /api/v1/store/send-test-email` if `email_template` overrides carry promotional content.

> **Note on cap changes**: as of v3 (2026-05-09), `monthly_spend_cap_cents` is freely settable within $50–$1,000 with no Shopify approval required. The legacy `cap_increase_requires_resubscribe` error is no longer returned. Values outside that range are rejected with `invalid_cap` (see the behaviour-change note above), not clamped.

## Typical Configurations

The 8 protected keys (`collection_enabled`, `review_request_trigger`, `review_request_delay_days`, `require_marketing_consent`, `auto_recharge_acknowledged_at`, `auto_recharge_acknowledged_by`, `verification_gate_disabled`, `review_request_transport`) are NOT shown in these examples — see [Eight keys are NOT settable](#eight-keys-are-not-settable-via-this-endpoint). Examples below cover what's settable via this PUT.

### Manual-only moderation, no digest
```json
{
  "settings": {
    "auto_moderation_preset": "manual",
    "digest_enabled": false
  }
}
```
All reviews land in pending for manual approval; any still pending 14 days after submission publish automatically. No weekly summary email.

### Balanced auto-moderation with chat experience + digest
```json
{
  "settings": {
    "default_experience": "chat",
    "auto_moderation_preset": "balanced",
    "digest_enabled": true
  }
}
```
Reviews scoring above the balanced threshold are published automatically; others wait for manual review for up to 14 days, then publish automatically. Weekly digest summarises pending + published activity.

### Form experience with relaxed moderation
```json
{
  "settings": {
    "default_experience": "form",
    "auto_moderation_preset": "relaxed",
    "review_request_delivery_fallback_days": 10,
    "digest_enabled": true
  }
}
```
Star + text form (no chat). Looser auto-publish threshold; tighter delivery fallback (10 instead of the 14 default).

> The `review_request_delivery_fallback_days` key IS settable through this PUT (it doesn't trigger a cohort cascade — only affects future fallback scheduling). The trigger and delay keys themselves are not.

## Widget Display Settings

### Key: provenance_badge_labels

**`PUT /api/v1/store/review-settings`** (store API key)

A map of **imported** platform → badge label, rendered next to (never instead of)
the verified-buyer badge on reviews from that source. Set once per source.

```json
{ "provenance_badge_labels": { "feefo": "Feefo Verified", "judgeme": "Imported from Judge.me" } }
```

Server-side handling — an API consumer will otherwise silently lose values:

- **Keys are allowlisted** to the imported platforms (`okendo`, `judgeme`,
  `yotpo`, `loox`, `csv`, `feefo`). A key outside that set — including `direct`
  or `public`, the platforms BetterReviews collects itself — is dropped, not
  rejected. Collected reviews can never carry a provenance badge.
- **Values are trimmed and clamped to 40 characters**, then trimmed again.
- **This key is REPLACED WHOLESALE, not merged.** `review_settings` deep-merges
  only `conversation_theme` and `email_template`; everything else is a top-level
  `Map.merge`. So `GET` the current map, modify it, and `PUT` the COMPLETE map.
  - Omitting a platform **deletes its label** — it is not left unchanged.
  - Sending `{"feefo": ""}` drops the blank, leaving `{}`, which then replaces
    the whole map and **removes every source's badge**, not just Feefo's.
- A non-map value resets the whole setting to `{}`.
- The badge is **provenance, not verification**. It is independent of
  `is_verified_buyer`, which is what syndicates to Google as `is_verified_buyer`
  and to Meta as `has_verified_purchase`. Do not use wording implying
  BetterReviews verified the purchase.

Changing a label re-bakes every product's cached review metafield, so the
storefront can take up to an hour on a large catalogue to show the new text.

### Key: show_branding

**`PUT /api/v1/store/review-settings`** (store API key)

Boolean. Hides the "Powered by BetterReviews" badge on the LiveView shopper
surfaces (AI chat, step-paced flow, classic form, review hub) and in
review-request emails. Only an explicit `false` hides it; absent or any other
value shows it.

```json
{ "show_branding": false }
```

- **Paid plans only.** The badge is a condition of the Free plan, so on a
  free-plan store this key is accepted and stored but has no effect — the
  entitlement is checked before the setting on every surface. It is not
  rejected, so a client can write it before upgrading.
- **The storefront theme reads a different source.** The reviews widget, star
  rating badge, Q&A block and quote marquee read `show_branding` from the
  `betterreviews.widget_settings` shop metafield (written by the merchant
  dashboard), gated by the BetterReviews-written `betterreviews.plan_flags`
  metafield. Setting the key here does NOT change the storefront; set both if
  you are driving the whole surface from the API.


### Key: reviewer_location_display

**`PUT /api/v1/store/review-settings`** (store API key)

How much of the reviewer's location the storefront shows next to a review
BetterReviews collected. The location is the city, state/province and country
from the order's shipping address — never the street address or postal code.

```json
{ "reviewer_location_display": "state" }
```

| Value | Shows | Example |
|-------|-------|---------|
| `"off"` | nothing | — |
| `"state"` (default) | US/Canada: state or province; elsewhere: country | "from Texas", "from Poland" |
| `"city"` | US/Canada: city and state/province; elsewhere: country | "from Austin, Texas" |

Server-side handling:

- **A missing key means `"state"`.** Stores created before this setting existed
  have no key and show the state label.
- **Any value other than the three above falls back to `"state"`** (same
  silent-fallback convention as the other enum settings), not a 422.
- **City is forward-only.** Only reviews submitted on or after September 25,
  2026 carry a displayable city; older reviews show the state even in
  `"city"` mode.
- **Imported reviews never carry a location**, and neither do reviews from the
  public (non-order) review form — the location comes only from the review
  request's order.
- The label itself is not settable per review; there is no API field that
  writes a reviewer's location.

The storefront label ships in a follow-up widget release; until then the value
is stored but has no visible effect. Changing it re-bakes every product's cached
review metafield, so the storefront can take up to an hour on a large catalogue
to reflect the new mode.


### Product-page content policy (ppo_content)

**`PUT /api/v1/store/review-settings`** (store API key)

What AI-written product-page copy (see [Product Optimizations](./optimizations.md#content-rules))
may talk about, and which product-page blocks the store publishes.

```json
{
  "settings": {
    "ppo_content": {
      "banned_topics": ["price", "promotions", "shipping_delivery", "customer_service", "other_retailers"],
      "banned_terms": ["bargain"],
      "enabled_widgets": ["features", "top_review", "reviews_summary", "faq"]
    }
  }
}
```

| Sub-key | Allowed values | Default |
|---------|----------------|---------|
| `banned_topics` | Any of `price` (price, cost, value for money), `promotions` (sales, discounts, coupons), `shipping_delivery` (shipping, delivery, arrival, stock), `customer_service` (customer service, returns, refunds), `other_retailers` (Amazon, Etsy, Walmart and similar). `[]` turns them all off. | All five |
| `banned_terms` | Up to 25 words or short phrases, 2–40 characters each: letters, digits, spaces, apostrophes and hyphens. Stored trimmed and lowercased. | `[]` |
| `enabled_widgets` | At least one of `features`, `top_review`, `reviews_summary`, `faq`, `seo_description`. | All five |

Server-side handling:

- **Banned topics are on by default for every store.** A store that never set
  `ppo_content` gets all five. To allow a topic, PUT `banned_topics` without it.
- **A banned term matches as a whole word**, plus simple plurals and verb
  endings (`order` → `orders`, `ordered`, `ordering`). That includes unrelated
  uses: `order` also matches "in order to".
- **A PUT replaces the whole object.** A sub-key you leave out goes back to its
  default — it is not merged with what is stored.
- **GET returns the effective policy, defaults filled in.** If you PUT that GET
  body back unchanged, the values are pinned: a later change to BetterReviews'
  defaults will not reach your store. Omit `ppo_content` from the PUT to stay on
  the defaults.
- **Invalid input is rejected, never corrected**: an unknown sub-key, an unknown
  topic or widget, a duplicate, an empty `enabled_widgets`, more than 25 terms,
  or a term with markup or other characters returns HTTP 422 and nothing in the
  request is saved:

```json
{
  "error": "invalid_ppo_content",
  "key": "ppo_content",
  "message": "ppo_content accepts banned_topics (...), banned_terms (...) and enabled_widgets (...)."
}
```

- **Disabled widgets** are not charged on regenerate, return `422
  widget_disabled` when named in `blocks_to_optimize`, and are left off the live
  page on publish (`omitted_widgets`).
- **It applies to the next generation only.** Existing drafts and live pages do
  not change until you regenerate them. Your own edits are never filtered.


### Toggle: only_marketing_ready_photos

**`PATCH /api/admin-ext/settings/widget-display`**

Auth: App Bridge JWT (admin-ext pipeline). Mass-assignment-narrowed — accepts ONLY the documented boolean key. Extra keys in the request body are silently dropped (NOT merged into `review_settings`).

**Body:**
```json
{ "only_marketing_ready_photos": true }
```

**Behavior:**
| Setting | What happens on storefront widget |
|---|---|
| `false` (default) | All non-hidden photos are shown. |
| `true` | Per-photo filter: shows when `vision_analysis IS NULL` OR `vision_analysis.marketing_usable = true`. Hides when `vision_analysis IS NOT NULL AND marketing_usable IS NOT TRUE`. **Imported reviews from Loox/Judge.me/Okendo always show** (they have no `vision_analysis`). |

**Response (200):**
```json
{ "ok": true, "only_marketing_ready_photos": true, "sync_started": true }
```
- `sync_started: true` when the value changed → `MetafieldSyncSweepWorker` enqueues a per-product metafield resync. Storefront updates within ~10 minutes.
- `sync_started: false` on idempotent PATCHes (value already matched) — no resync overhead.

**Errors:**
- `422` — `only_marketing_ready_photos` missing or non-boolean.
- `403` — JWT not for this store or invalid.

**Settings audit log:** every change is recorded in `platform.settings_audit_log` with actor `admin_ext:widget_display`.

## Email Moderation Settings (admin-ext)

Email-driven moderation lets a merchant's CS team approve / reply / archive pending reviews directly from their inbox. The endpoints below are scoped to the Shopify admin extension and require an App Bridge JWT — they are NOT part of the public API-key surface.

Authentication: App Bridge JWT on the `:shopify_admin_ext` pipeline. `store_id` is derived from the `dest` claim; never trust body-supplied store IDs (every endpoint rejects them).

### Get email-moderation settings

**`GET /api/admin-ext/email-moderation/settings`**

**Response (200):**
```json
{
  "settings": {
    "email_actions_enabled": false,
    "pending_notification_mode": "instant",
    "auto_dm_from_email_action": true
  }
}
```

### Update email-moderation settings

**`PATCH /api/admin-ext/email-moderation/settings`**

Mass-assignment-narrowed — the controller accepts only the three documented keys. Extra keys are silently dropped (NOT merged into `review_settings`).

**Body:**
```json
{
  "email_actions_enabled": true,
  "pending_notification_mode": "instant",
  "auto_dm_from_email_action": true
}
```

**Setting reference:**

| Key | Type | Default | Description |
|---|---|---|---|
| `email_actions_enabled` | boolean | `false` | Master toggle for the entire email-driven moderation surface. When `false`, no notification emails are sent and no email-action links work. |
| `pending_notification_mode` | string | `"instant"` | `"instant"` sends a notification email per pending review (one email per review, deduplicated on `(store_id, review_id)`). This is the resting default once `email_actions_enabled` is on. `"digest_only"` silences per-review sends and is reserved for the upcoming digest worker. `"off"` is functionally equivalent to flipping `email_actions_enabled` off. |
| `auto_dm_from_email_action` | boolean | `true` | When `true`, approving a review from an email action fires the merchant's standard auto-thank-you DM via Shopify Flow's `review-created` trigger. When `false`, the DM is suppressed for ALL email-action approvals — useful when you want approvals from email to publish silently. The rep can also opt out per-review via a checkbox on the email confirmation page. |

### List recipients

**`GET /api/admin-ext/email-moderation/recipients`**

**Response (200):**
```json
{
  "recipients": [
    {
      "id": 1234,
      "email": "s••@example.com",
      "state": "active",
      "notify_reviews": true,
      "notify_support": false,
      "verification_source": "email_click",
      "verified_at": "2026-05-12T14:30:00Z",
      "verification_expires_at": null,
      "inserted_at": "2026-05-12T14:20:00Z"
    }
  ]
}
```

Emails are masked (`first-letter ••@domain`) on the response. Full plaintext is never serialized to the admin UI.

**Fields added in C9 (Unified Support Notifications, May 2026):**

- `notify_reviews` (boolean) — receives V1 per-review moderation notification emails
- `notify_support` (boolean) — receives the support email for reviews the AI flags as a support issue + chat-bubble support forwards
- `verification_source` (string) — `"email_click"` for recipients added through the admin and verified via email link; `"legacy_migration"` for rows backfilled from the legacy `store.support_emails` array by the C7 mix task

At least one of `notify_reviews` / `notify_support` must be true (DB CHECK + changeset + UI client gate). The legacy `role` enum (`"moderation" | "support" | "both"`) is server-derived from the flags; PATCH requests cannot supply `role` directly.

### Update a recipient's notify flags

**`PATCH /api/admin-ext/notifications/recipients/:id`**

**Body:**
```json
{ "notify_reviews": true, "notify_support": true }
```

Updates the two boolean flags on a recipient row in lockstep with the legacy `role` enum (server derives `role`). Returns the serialized recipient on success.

**Errors:**
- `422 both_off` — both flags are false (the at-least-one-true invariant)
- `404` — recipient not in current store (cross-tenant defense)

### Add a recipient

**`POST /api/admin-ext/email-moderation/recipients`**

**Body:**
```json
{
  "email": "sarah@example.com",
  "added_by": "owner@example.com",
  "notify_reviews": true,
  "notify_support": true
}
```

Creates a `pending_verification` row and dispatches a one-time verification email with a 7-day-expiry link. The recipient must click the link to activate; until then they receive no notifications.

`notify_reviews` / `notify_support` are optional and set the row's flags explicitly; `role` is always derived server-side from them and is never accepted from the body. Only literal booleans are honoured — a missing or non-boolean value falls back to the historical default (`notify_reviews: true`, `notify_support: false`), so existing integrations are unaffected. Send `notify_support: true` when this address should receive customer-support forwards.

Per-store cap: 5 recipients combined across `active` and `pending_verification` states. Re-adding a previously revoked address is allowed (creates a new row, preserves the audit trail).

**Errors:**
- `422` — invalid email shape, duplicate of an active/pending row, cap reached
- `422 both_off` — both `notify_reviews` and `notify_support` explicitly `false` (the at-least-one-true invariant)
- `429` — verification rate limits exceeded (5/min/store, 20/day/store, or 3/recipient/day)

### Revoke a recipient

**`DELETE /api/admin-ext/email-moderation/recipients/:id`**

Soft-delete (state → `revoked`). Row stays in the DB for audit; the address can be re-added later without conflicts.

### Resend verification

**`POST /api/admin-ext/email-moderation/recipients/:id/resend-verification`**

Re-mints a verification token and resets the 7-day expiry window for a `pending_verification` or `expired` row. Rate-limited to 3 per recipient per day.

### Invalidate all pending notification links

**`POST /api/admin-ext/email-moderation/invalidate-all-tokens`**

Atomically bumps the store's `action_token_generation` counter. Every in-flight `review_action_v1` token immediately fails verification on the next click. Use this when a teammate leaves or you suspect a phishing attempt.

**Response (200):**
```json
{ "ok": true, "new_generation": 7 }
```

Idempotent — repeated calls keep advancing the counter. Existing notification emails become dead links. Future notifications mint tokens at the new generation.

**Audit log:** every email-moderation settings change and recipient lifecycle event records to `platform.settings_audit_log` with actor `admin_ext:email_moderation` plus the specific event type. Alert thresholds: 10 settings changes per 24h per store fire an ops alert.

## Reactiv Integration (admin-ext)

Reactiv is a partner that builds native mobile apps for Shopify merchants. The Reactiv integration lets BetterReviews content (stars, summaries, per-product mobile bullets) render inside those mobile apps. Onboarding is a merchant-issued API key: the merchant generates a `ppo_…` key here, pastes it into their Reactiv dashboard, and Reactiv calls `GET /api/v1/partners/reactiv/widget-tokens` with it. The merchant-facing admin-extension surface owns four operations: read tile state, create/regenerate the key, edit per-product content, and disconnect.

Auth: App Bridge JWT (admin-ext pipeline). All endpoints derive `current_store_id` from the JWT `dest` claim — never trust client-supplied store IDs.

Entitlement: `:reactiv_integration` gates `POST /key`, `GET /products/:product_id` and `PATCH /products/:product_id` (included on Better and Studio, not on Free or Good; on legacy plans, Growth and above). `:state` and `:disconnect` are intentionally NOT gated so a merchant whose plan dropped the integration can still see the stripped-state banner and either re-upgrade or revoke the key.

### Read tile state

**`GET /api/admin-ext/integrations/reactiv/state`**

Returns the three-state tile shape the Gadget tile reads: `disconnected` (no active key), `connected` (active key + entitled + not paused), `plan_stripped` (active key, but the entitlement is gone OR the store is soft-paused after a plan change — `reactiv_paused_at` set). Metafields are stripped and `widget-tokens` returns `403 integration_disabled` in both `plan_stripped` cases.

**Response (200):**
```json
{
  "state": "connected",
  "key": {
    "prefix": "ppo_xxxxxxxx",
    "created_at": "2026-09-16T10:15:00Z",
    "last_used_at": "2026-09-16T11:02:00Z"
  },
  "entitled": true,
  "last_sync_at": "2026-09-16T10:23:00Z"
}
```

`key` is `null` when `state` is `disconnected`. Only the key prefix is ever returned — the full key exists once, in the create response. Timestamps serialize as ISO 8601 strings or `null`.

**Errors:**
- `404 {"error": "store_not_found"}` — store row missing (extremely rare; JWT auth almost always succeeds when the store exists).

### Create / regenerate key

**`POST /api/admin-ext/integrations/reactiv/key`**

Mints the store's Reactiv API key. Body is empty. Regeneration is the same call: any existing key is revoked in the same transaction, so the old key stops working immediately. Also creates the three `betterreviews_reactiv.*` storefront metafield definitions (fail-soft) and republishes existing per-product content.

**Response (200):**
```json
{
  "key": "ppo_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
  "prefix": "ppo_xxxxxxxx",
  "created_at": "2026-09-16T10:15:00Z"
}
```

`key` is returned **once** and never again — the server stores only a hash. Response carries `Cache-Control: no-store`. The key is scoped `["reactiv"]` and is accepted only on `GET /api/v1/partners/reactiv/widget-tokens` (1,200 req/min per store, 6,000/min per IP); every merchant API route rejects it with `401`.

**Errors:**
- `403 {"error": "entitlement_required", "feature": "reactiv_integration"}`
- `404 {"error": "store_not_found"}`
- `429 {"error": "rate_limited"}` — per-store bucket exceeded (5 creations per 24h, shared with `POST /api/v1/integrations/reactiv/connect`).
- `500 {"error": "internal_error"}`

**Audit log:** writes `platform.settings_audit_log` with actor `merchant:proxy` and `keys_changed @> ['reactiv_integration_enabled']` (`<false>` → `<true>`). Telemetry: `[:ppo, :reactiv, :key_created]` (the create/regenerate counterpart to `[:ppo, :reactiv, :disconnected]`).

### Per-product mobile content read

**`GET /api/admin-ext/integrations/reactiv/products/:product_id`**

Returns the merchant's per-product mobile-content config. `:product_id` accepts bare numeric (`8901234567890`) or Shopify GID form (`gid://shopify/Product/8901234567890`). When no row exists, returns the canonical default shape.

**Response (200, configured row):**
```json
{
  "external_product_id": "8901234567890",
  "override_mobile_bullets": true,
  "mobile_bullets": ["Hand-finished in Portland", "Free returns for 90 days"],
  "show_reviews_summary": true,
  "product_content_block_enabled": true
}
```

**Response (200, default when no row exists):**
```json
{
  "external_product_id": "8901234567890",
  "override_mobile_bullets": false,
  "mobile_bullets": null,
  "show_reviews_summary": true,
  "product_content_block_enabled": true
}
```

**Errors:**
- `400 {"error": "invalid_product_id"}` — Path param isn't bare numeric or a valid Shopify GID.
- `403 {"error": "entitlement_required", "feature": "reactiv_integration"}` — Store lacks the `:reactiv_integration` entitlement (included on Better and Studio, not on Free or Good; on legacy plans, Growth and above).

### Per-product mobile content update

**`PATCH /api/admin-ext/integrations/reactiv/products/:product_id`**

Mass-assignment narrowed — accepts ONLY the 4 documented keys. Extra keys (theme, store_id, deleted_at, etc.) are silently dropped before reaching the changeset.

**Request body:**
```json
{
  "override_mobile_bullets": true,
  "mobile_bullets": ["Hand-finished", "Free returns"],
  "show_reviews_summary": true,
  "product_content_block_enabled": true
}
```

Constraints (mirrored client-side in `validateBulletEdit`):
- `mobile_bullets`: max 6 entries, each ≤ 80 characters.
- `mobile_bullets` MUST be null when `override_mobile_bullets = false` (CHECK constraint `reactiv_product_content_override_bullets_shape`).
- `mobile_bullets` MUST contain at least one non-blank bullet after HTML-stripping when `override_mobile_bullets = true`. Bullets are HTML-stripped and blanks dropped server-side, so `["<b></b>"]` arrives as `[]`; the changeset rejects the empty list (the CHECK constraint only requires non-null).
- `show_reviews_summary` adds a reviews-summary section, published only alongside the features section. A summary-only block is never written: with no bullets, nothing is published.

**Response (200):** Same shape as GET.

**Errors:**
- `400 {"error": "invalid_product_id"}`
- `403 {"error": "entitlement_required", "feature": "reactiv_integration"}`
- `404 {"error": "store not found"}` — extremely rare.
- `422 {"error": "validation_failed", "errors": {"mobile_bullets": ["..."]}}` — Length-cap or shape violation, or override on with no bullets.

On success, enqueues a `MetafieldSyncWorker scope: "reactiv_block"` job that publishes the resolved content blob to Shopify's `betterreviews_reactiv.product_content_block` metafield, or removes all three `betterreviews_reactiv.*` metafields when there are no bullets.

### Disconnect

**`POST /api/admin-ext/integrations/reactiv/disconnect`**

Merchant-initiated teardown. Body is empty. Calls `Platform.disable_reactiv_integration/2 actor: "merchant:proxy"` — revokes **every** active `store-reactiv` key row (Reactiv's next `widget-tokens` call gets `401`), clears the paused marker, and enqueues `MetafieldSyncWorker scope: "reactiv_block_strip"` for every active product content row. A `plan_stripped` merchant who disconnects therefore lands on `disconnected`, not back in the paused state.

**Response (200):**
```json
{ "status": "disconnected" }
```

**Errors:**
- `404 {"error": "store_not_found"}`
- `429 {"error": "rate_limited"}` — Per-store bucket exceeded (5 disconnect attempts per 24h, shared with `/api/v1/integrations/reactiv/disconnect`). The bucket caps Oban fan-out (5×N strip jobs per 24h) and audit-log spam.
- `500 {"error": "internal_error"}`

**Idempotency:** `Platform.disable_reactiv_integration/2` returns `{:error, :not_connected}` when no active key exists; a replay does not write a new audit row or re-fan-out strip jobs.

**Retention / reconnection:** there is no purge clock. Revoking strips the `betterreviews_reactiv.*` metafields but keeps the merchant's per-product content rows (merchant-authored, no PII; `shop/redact` cascades them). Generating a new key republishes them, so a reconnect restores the previous mobile content.

**Audit log:** writes `platform.settings_audit_log` with actor `merchant:proxy` and `keys_changed @> ['reactiv_integration_enabled']`. Telemetry: `[:ppo, :reactiv, :disconnected]` with `actor: "merchant:proxy"`. Alert threshold: 5 disconnects per 24h **for that store** (scoped by store and to true→false flips; tile and merchant-API disconnects count together) fires an OpsAlert once per window.

### CORS preflight

Every POST/GET/PATCH route above also accepts `OPTIONS` for CORS preflight. `CORSPlug` short-circuits with 204 when the request carries `Access-Control-Request-Method`. Bare OPTIONS (no CORS headers) falls through to JWT auth and returns 401 — expected behavior.

## PDQ Integration (admin-ext)

PDQ (Pretty Damn Quick) runs Shopify checkout and delivery-tracking experiences. The merchant generates a `ppo_…` key here and pastes it into PDQ's BetterReviews connector; PDQ calls the partner endpoints under `/api/v1/partners/pdq/` (shipped separately) with it. The merchant-facing admin-extension surface owns three operations: read tile state, create/regenerate the key, and disconnect. There are no per-product settings.

Auth: App Bridge JWT (admin-ext pipeline). All endpoints derive `current_store_id` from the JWT `dest` claim — never trust client-supplied store IDs.

Entitlement: `:pdq_integration` gates `POST /key` (included on Better and Studio, and on the grandfathered Growth, Scale, Founder, Pro and Enterprise plans; not on Starter, legacy Reviews, Free or Good). `:state` and `:disconnect` are intentionally NOT gated so a merchant whose plan dropped the integration can still see the stripped-state banner and either re-upgrade or revoke the key.

### Read tile state

**`GET /api/admin-ext/integrations/pdq/state`**

Same three states as Reactiv: `disconnected` (no active key), `connected` (active key + entitled + not paused), `plan_stripped` (active key, but the entitlement is gone OR `pdq_paused_at` is set after a plan change). PDQ's partner calls are refused in both `plan_stripped` cases.

**Response (200):**
```json
{
  "state": "connected",
  "key": {
    "prefix": "ppo_xxxxxxxx",
    "created_at": "2026-09-25T10:15:00Z",
    "last_used_at": "2026-09-25T11:02:00Z"
  },
  "entitled": true
}
```

`key` is `null` when `state` is `disconnected`. Only the prefix is ever returned. There is no `last_sync_at` (PDQ pulls; nothing is published to Shopify).

**Errors:**
- `404 {"error": "store_not_found"}`

### Create / regenerate key

**`POST /api/admin-ext/integrations/pdq/key`**

Mints the store's PDQ key. Body is empty. Regeneration is the same call: any existing `store-pdq` key is revoked in the same transaction, so the old key stops working immediately. Also clears `pdq_paused_at`.

**Response (200):**
```json
{
  "key": "ppo_xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx",
  "prefix": "ppo_xxxxxxxx",
  "created_at": "2026-09-25T10:15:00Z"
}
```

`key` is returned **once** and never again — the server stores only a hash. Response carries `Cache-Control: no-store`. The key is scoped `["pdq"]` and is accepted **only under `/api/v1/partners/pdq/`**; every other route (merchant API, MCP, the Reactiv partner surface) answers `401 {"detail": "Invalid API key"}`.

**Errors:**
- `403 {"error": "entitlement_required", "feature": "pdq_integration"}`
- `404 {"error": "store_not_found"}`
- `429 {"error": "rate_limited"}` — per-store bucket `pdq_key_create:<store_id>` exceeded (5 creations per 24h, shared with `/api/v1/integrations/pdq/connect`).
- `500 {"error": "internal_error"}`

**Audit log:** writes `platform.settings_audit_log` with actor `merchant:proxy` and `keys_changed @> ['pdq_integration_enabled']` (`<false>` → `<true>`). Telemetry: `[:ppo, :pdq, :key_created]`.

### Disconnect

**`POST /api/admin-ext/integrations/pdq/disconnect`**

Merchant-initiated teardown. Body is empty. Calls `Platform.disable_partner_integration(store_id, "pdq", actor: "merchant:proxy")` — revokes **every** active `store-pdq` key row (PDQ's next call gets `401`) and clears `pdq_paused_at`. Nothing is stored on the Shopify side, so there is nothing to strip.

**Response (200):**
```json
{ "status": "disconnected" }
```

**Errors:**
- `404 {"error": "store_not_found"}`
- `429 {"error": "rate_limited"}` — per-store bucket `pdq_disconnect:<store_id>` exceeded (5 disconnect attempts per 24h, shared with `/api/v1/integrations/pdq/disconnect`).
- `500 {"error": "internal_error"}`

**Idempotency:** a store with no active key still gets `200 {"status": "disconnected"}`, with no new audit row.

**Audit log:** writes `platform.settings_audit_log` with actor `merchant:proxy` and `keys_changed @> ['pdq_integration_enabled']` (`<true>` → `<false>`). Telemetry: `[:ppo, :pdq, :disconnected]`. Alert threshold: 5 disconnects per 24h for that store (tile and merchant-API disconnects count together) fires an OpsAlert once per window.

### CORS preflight

All three routes also accept `OPTIONS`; `CORSPlug` answers 204 when the request carries `Access-Control-Request-Method`. Bare OPTIONS falls through to JWT auth and returns 401.

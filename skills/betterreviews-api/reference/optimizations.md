# Product Optimizations API

> **Availability:** all endpoints in this section require the `product_pages` entitlement. Without it, write calls and the history list (`GET /products/:id/optimizations`) return `403 entitlement_required`, and the single-optimization read (`GET /products/:id/optimization`) returns `200` with `content: null` / `available_on_pro: true`. **Better** and **Studio** include it. On legacy plans (no longer sold), it is available on Growth and above, and on legacy Pro and Enterprise; stores on the legacy Starter plan do not have it. The **Good** plan does not include it but gets a capped sneak peek of these endpoints instead (see [Good-plan sneak peek](#good-plan-sneak-peek)). The **Free** plan does not include it, and neither does a cancelled store (cancelling returns the store to Free); those calls return `403 entitlement_required`, and every LLM-backed endpoint returns `402 subscription_required`. See [Pricing](https://betterreviews.app/pricing).

Generate, edit, approve, and publish AI product page content (key features, top review, review summary, FAQ, SEO description) built from review data. Publishing writes it to Shopify product metafields that the theme blocks render; your product description itself is not rewritten.

## Workflow

1. **Start** → `POST /products/:id/optimize` (returns 202, async)
2. **Poll** → `GET /products/:id/optimization` until `status` is `draft` or `approved`
3. **Edit** (optional) → `PATCH /products/:id/optimization` with modified content
4. **Approve** → `POST /products/:id/optimization/approve`
5. **Publish** → `POST /products/:id/optimization/publish` (writes to Shopify metafield)

## Good-plan sneak peek

A store on the **Good** plan has no `product_pages` entitlement, but its `marketing_peek` opens these REST endpoints (optimize, read, list, edit, re-check, regenerate, feedback, approve, publish, discard) under fixed caps. They are counted over **any 30 days** — a rolling window that is not reset by the billing date or by a plan change, so activity from before a downgrade still counts:

- **2 products drafted.** Re-optimizing or regenerating a product already drafted in the window does not use another slot.
- **1 free publish.** It draws no credits. Re-publishing that same product is allowed; publishing a second product is not.
- **12 generations**, regenerations included. Regenerations past five free per block still cost 1 credit each, as on every plan.
- **20 fact checks a day** on edit and re-check.

Past any cap the endpoint returns **`402 peek_limit_reached`** with body `{"error": "peek_limit_reached", "feature": "product_pages"}` — this uses `error`, not `detail`. A Good store gets this instead of `429 unpublished_optimization_limit` and `402 credit_limit_reached`. Upgrading to Better lifts the caps. The MCP optimization tools (`get_optimization`, `regenerate_optimization`, `edit_optimization_widget`, `recheck_optimization`, `approve_optimization`, `publish_optimization`, `flag_optimization_widget`) are **not** part of the peek and return `entitlement_required` on Good.

## Start Optimization

**`POST /api/v1/products/:product_id/optimize`**

Starts async AI optimization. Use the internal product ID (from `/products` list or `/products/lookup`).

**Request:**
```json
{
  "feedback": "Focus on fabric quality and comfort",
  "blocks_to_optimize": ["features", "seo_description"],
  "featured_review_id": 561027
}
```

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `feedback` | string | No | Instructions for the AI (tone, focus areas) for **this run only** — it is not remembered for later regenerations. For standing rules use the store's [`ppo_content` setting](#content-rules). Max 1,000 characters; no markup, instruction-like phrasing or contact details |
| `blocks_to_optimize` | string[] | No | Specific sections to optimize. **`blocks_to_optimize` is canonical**; `blocksToOptimize` is accepted as an alias. If you send both, the snake_case list is used and the camelCase one is ignored — the two are never merged |
| `featured_review_id` | integer | No | Review id to use for the `top_review` widget. Skips automatic selection entirely |

**`featured_review_id`** must name a review of this product that is approved, not hidden, rated 4★ or better, and at least 15 words long. Anything else — including a review belonging to another store — produces an empty `top_review` widget with `reason: "requested_review_invalid"` on the verification report; the API never says which rule failed.

**`422 invalid_featured_review_id`** — `featured_review_id` was not a positive integer, **or** `blocks_to_optimize` was set and did not include `top_review` (a featured review with no top-review block to land in is rejected, never silently ignored). Nothing is generated and nothing is charged.

**`422 invalid_prompt_text`** — `feedback` contains markup, instruction-like phrasing or contact details, or exceeds 1,000 characters after sanitization.

**`422 widget_disabled`** — `blocks_to_optimize` named a block the store has turned off in [`ppo_content.enabled_widgets`](#content-rules), or no enabled block was left to generate. Nothing is generated and nothing is charged. With `blocks_to_optimize` omitted, only the enabled blocks count toward the regeneration cap.

**Response (202):**
```json
{"id": "uuid", "status": "pending", "version": 1, "created_at": "..."}
```

If a draft already exists for the product, this counts as a whole-page regeneration — same five-free-per-block cap and same `402 insufficient_credits` as [Regenerate](#regenerate). A product with no draft (or whose latest optimization is published) is a first generation: free and uncounted.

**Re-optimizing a draft with `blocks_to_optimize`** regenerates only the listed blocks and carries the others over from the draft it replaces, the same as [Regenerate](#regenerate). (Before 2026-10-09 the new draft held only the listed blocks.)

**`429 unpublished_optimization_limit`** — you've reached the per-period maximum of products optimized-but-not-published. Publish a draft to unlock the next, or wait for the next billing period. Re-optimizing a product you've already drafted this period is exempt. On the Good plan the draft cap is the sneak peek's instead: `402 peek_limit_reached` (see [Good-plan sneak peek](#good-plan-sneak-peek)).

**`409 optimization_in_progress`** — returned when the product's current optimization is still `pending` or `in_progress`. Poll `GET /optimization` until it reaches `draft` or `failed`, then retry.

## Get Current Optimization

**`GET /api/v1/products/:product_id/optimization`**

**Response (200):**
```json
{
  "id": "uuid",
  "version": 3,
  "status": "draft",
  "content": {
    "description": "...",
    "features": ["..."],
    "seo_title": "...",
    "seo_description": "..."
  },
  "created_at": "2026-03-27T10:00:00Z",
  "published_at": null,
  "error_message": null
}
```

## List All Versions

**`GET /api/v1/products/:product_id/optimizations?limit=10&offset=0`**

## Edit Optimization

**`PATCH /api/v1/products/:product_id/optimization`**

**Request:**
```json
{"content": {"features": {"features": ["Grips on wet rock", "..."]}}}
```

### Why a `top_review` widget can be empty

`top_review` ships a customer review verbatim, so it is left empty rather than
filled with anything weaker. When it is empty, the widget's entry on the
server-side verification report carries a `reason`:

| `reason` | Meaning |
|---|---|
| `no_candidates` | Nothing in the retrieved set was an approved, visible, 4★+ review of at least 15 words |
| `requested_review_invalid` | A `featured_review_id` was supplied but did not meet every one of those rules for this product |

The reason is never part of widget content — an empty `top_review` is omitted
from the published page entirely rather than rendered as a blank block.

`content` accepts only the five widget keys: `features`, `top_review`,
`reviews_summary`, `faq`, `seo_description`. Anything else — including
`_metadata` and `verification_status` — is rejected.

Edited text has not been fact-checked, so an edit re-runs the fact check over the
widgets you changed (see [Fact check](#fact-check)). A widget you resubmit
byte-identical is skipped entirely — not re-checked, and not counted against the
rate limit.

**Edits are fact-checked, not style-checked.** The content rules (banned topics
and words, the one-drawback-per-page cap, see [Content rules](#content-rules))
apply only to generated text — your own words are yours. The fact check does
apply: a quote must match a source review **exactly**, so a near-quote you typed
(changed wording, fixed spelling inside the quotation marks) is removed as
`inexact_quote`.

Edit and re-check responses carry `removed_on_verify`, a summary of what the
check took out of the widgets that call checked:

```json
"removed_on_verify": [
  {"widget": "features", "count": 2, "reasons": ["inexact_quote", "unsupported_claim"]}
]
```

An empty list means nothing was removed (or the check is still running — see
202 below). The removed sentences themselves are in
`verification.widgets[<key>].removed`.

A draft generated before the fact check shipped carries no report and no record
of the reviews it was written from. Editing one saves the text and leaves it
unchecked (`verification: null`); it cannot be checked after the fact, so
regenerate it to publish.

**Response (200)** — the check finished inline (up to two changed widgets). The
body is the optimization, including the updated `content` and the `verification`
report.

**Response (202)** — more than two widgets changed, or the checker was briefly
unreachable. The content is already saved; the check finishes in the background.
`verification_status` is `"pending"` and publishing is blocked until it resolves.
Poll `GET /optimization`.

**`422 invalid_widget_key`** — `content` carried a key that is not one of the five
widgets.

**`422 invalid_content`** — `content` carried a fractional number. Widget content
may only use whole numbers; a fractional one cannot be hashed identically on both
sides of the fact check.

**`409 optimization_changed`** — the draft changed while the check was running
(another editor, or a regeneration). Reload the draft and re-apply your edit.

## Regenerate

**`POST /api/v1/products/:product_id/optimization/regenerate`**

Creates a new version. Accepts same params as start (`feedback`, `blocks_to_optimize`, `featured_review_id`), with the same `422 invalid_prompt_text` and `422 invalid_featured_review_id` rules.

When `blocks_to_optimize` is set, the widgets you don't list are carried over from the previous version — only the listed blocks are regenerated.

**Accepted `blocks_to_optimize` values:** `features`, `top_review`, `reviews_summary`, `faq`, `seo_description`. Hyphenated spellings (`seo-description`) are accepted and normalized, and `blocksToOptimize` is accepted as an alias for the field name itself (snake_case wins when both are sent). The reviews-summary sub-sections `summary`, `best_features`, `quality_feedback`, `top_quotes` all resolve to the `reviews_summary` block and share its counter. Unrecognized names are ignored as long as at least one recognized name remains. Omit the field (or send an empty array) to regenerate the whole page.

**`422 invalid_blocks`** — `blocks_to_optimize` was not a list, or named no recognized block. Nothing is regenerated and nothing is charged; it is never silently treated as a whole-page regeneration.

**`422 widget_disabled`** — `blocks_to_optimize` named a block the store has turned off in [`ppo_content.enabled_widgets`](#content-rules). Regenerating the whole page charges only the enabled blocks.

**A different top review.** Regenerating `top_review` with `feedback` takes the review the product's previous version featured off the table — the current draft's, or after a publish the live page's — so the new draft features a different one (when another eligible review exists).

**Cost:** the first generation of a draft is free and is not counted — that includes regenerating a product that has no draft yet, and the first regenerate after a publish (which starts a new draft). After that each block gets **5 free regenerations per draft**; regenerating the whole page counts one against every block. Past 5, a regenerated block costs **1 AI credit** (whole page: up to 5) from the same pool as AI-collected reviews. The counters reset when you publish the product.

Every optimization response carries the current counters for the product's unpublished draft:

| Field | Type | Description |
|-------|------|-------------|
| `regeneration_counts` | object | Regenerations used this draft, keyed by block |
| `free_remaining` | object | `max(0, 5 - used)` per block |
| `next_regeneration_cost` | integer | AI credits a whole-page regenerate would cost right now |

```json
{
  "regeneration_counts": {"features": 5, "top_review": 1, "reviews_summary": 0, "faq": 0, "seo_description": 0},
  "free_remaining": {"features": 0, "top_review": 4, "reviews_summary": 5, "faq": 5, "seo_description": 5},
  "next_regeneration_cost": 1
}
```

**`402 insufficient_credits`** — returned on regenerate when the store has no AI credits left to pay for an over-cap block. This is a different string from the `402 credit_limit_reached` returned on publish — key on `detail`, not the status. Enable auto-recharge or upgrade, then retry.

**`409 optimization_in_progress`** — returned when the product's current optimization is still `pending` or `in_progress`. Poll `GET /optimization` until it reaches `draft` or `failed`, then retry.

## Mark a generation as low quality

**`POST /api/v1/products/:product_id/optimization/feedback`**

Tells us one block of the product's **latest** optimization is bad. The optimization is resolved server-side — the body names a block, never a row id.

```json
{"widget": "features", "reason": "hallucinated", "note": "invented a care instruction"}
```

| Field | Type | Required | Description |
|-------|------|----------|-------------|
| `widget` | string | yes | One of `features`, `top_review`, `reviews_summary`, `faq`, `seo_description`. Hyphenated spellings and reviews-summary sub-sections normalize the same way as `blocks_to_optimize` |
| `reason` | string | yes | One of `hallucinated`, `off_brand`, `too_short`, `other` |
| `note` | string | no | Free text, max 500 characters after sanitization. HTML, instruction-like phrasing and contact details are rejected |

```json
{
  "flagged": true,
  "refunded": true,
  "regeneration_counts": {"features": 2, "top_review": 0, "reviews_summary": 0, "faq": 0, "seo_description": 0},
  "free_remaining": {"features": 3, "top_review": 5, "reviews_summary": 5, "faq": 5, "seo_description": 5},
  "next_regeneration_cost": 0
}
```

**The flag is always recorded. The refund is not.** `refunded` is true only when **our own fact check agrees with you** — that block's verification report came back as something other than `verified`, or it had sentences stripped out of it. A block the check passed cleanly is recorded with `refunded: false`. A block generated before the fact check shipped has no report, so it never refunds.

A refund voids the most recent regeneration of that block: the free slot comes back and any AI credit it cost drops out of your usage for the period. **A voided charge does not refund an auto-recharge block you have already purchased** — that money is spent with Shopify.

**Ceiling:** at most **20 refunded flags per store per billing period**. Flags past the ceiling are still recorded, with `refunded: false`.

**Idempotent:** flagging the same block of the same optimization twice stores nothing new and never refunds twice — the second call returns the first call's `refunded`. Regenerating that block produces a new optimization, which can be flagged on its own.

**Inline on regenerate.** To flag what you're replacing in the same call, send `previous_quality: "low"` plus `reason` (and optionally `note`) to `POST /optimization/regenerate`. The flag is applied to every block that call regenerates, **before** the new regeneration is priced — so a refunded slot is free again for it.

**`422 invalid_prompt_text`** — the `note` contains markup, instruction-like phrasing or contact details, or exceeds 500 characters. Returned by both the feedback endpoint and the inline form on regenerate.

**`404`** — the product has no optimization at all (or belongs to another store). There is nothing to flag; start an optimization first.

**`500 flag_write_failed`** — the flag could not be written. Nothing was recorded and nothing was refunded; retry.

**Rate limit:** 20 requests per hour per store.

## Approve

**`POST /api/v1/products/:product_id/optimization/approve`**

## Publish to Shopify

**`POST /api/v1/products/:product_id/optimization/publish`**

Writes the optimization content to the Shopify product metafield and updates the storefront.

**Cost:** the first generation of a draft is free, and so are the first five regenerations of each block (see [Regenerate](#regenerate)). Publishing draws **5 AI credits** per distinct product, per billing period (re-publishing the same product in the same period is free), on every store — except the Good plan's one free sneak-peek publish, which draws no credits.

**Rate limit:** 30 requests/hour/store (shared with the MCP `publish_optimization` tool) → `429`.

**`402 subscription_required`** — the store's subscription is not active (pending, cancelled or frozen). Publishing draws credits and writes live storefront content, so it needs an active subscription like the generation endpoints do. Body uses `error`, not `detail`.

**`402 credit_limit_reached`** — returned on publish when the store's credit pool for the period is exhausted. Enable auto-recharge and extra credits bill at the plan's block rate; with auto-recharge active, publish proceeds and bills the overage.

**`402 peek_limit_reached`** — Good plan only: the store already published a different product in the last 30 days. Body `{"error": "peek_limit_reached", "feature": "product_pages"}`. See [Good-plan sneak peek](#good-plan-sneak-peek).

**`422 unverified_content`** — the draft has not passed the fact check. The body
carries `verification_status` and `can_recheck`:

- `can_recheck: true` — a widget is `pending` (a check is running or was
  interrupted) or was edited after it was checked. Wait for it, or call
  [Re-check](#re-check).
- `can_recheck: false` — the draft predates the fact check entirely and carries
  no report. It cannot be re-checked; regenerate it to publish.

A widget whose status is `insufficient_evidence` does NOT block publishing — it
is **left off the live page** instead. It means the reviews and the product spec
could not support enough text to fill the widget. A block the store has turned
off in [`ppo_content.enabled_widgets`](#content-rules) is also left off, and does
not block publishing even if it was never checked. The stored draft keeps both.

The publish response lists what was left off:

```json
"omitted_widgets": [
  {"widget": "faq", "reason": "insufficient_evidence"},
  {"widget": "seo_description", "reason": "disabled"}
]
```

A draft generated before the fact check shipped (no report) omits nothing on
evidence grounds.

## Re-check

**`POST /api/v1/products/:product_id/optimization/recheck`**

Re-runs the fact check over every widget whose status is `unverified` or
`pending`. Widgets that already passed are left exactly as they are — their
report and their text are untouched.

Same response contract as an edit: **200** when two or fewer widgets needed
checking (the body carries the finished `verification`), **202** when more did
and the check finishes in the background (`verification_status: "pending"`).

**`422 legacy_draft_regenerate`** — the draft predates the fact check and carries
no record of the reviews it was written from, so there is nothing to check it
against. Regenerate it.

**`422 invalid_content`** — the stored draft holds a fractional number, which
cannot be hashed identically on both sides of the check. Regenerate it.

`source_review_ids` is the set the check was run against: the reviews the
generator actually read, plus the reviews behind any verbatim quote the draft
ships (the top review and the quote bank). Those quoted reviews are never
evicted by the cap.

A draft whose `source_review_ids` no longer resolve (the reviews were deleted or
erased under GDPR) comes back `unverified` with `reason: "no_sources"` and stays
that way however often it is re-checked — regenerate it. A draft that never had
any source reviews is a different case: it is checked against the product spec
alone and can pass.

Rate limited with the same 60/hour/store budget as edits that change something.

## Fact check

Every generated widget is checked against the reviews it was written from and the
merchant's own product spec before it can be published. Two passes:

1. **Quotes** (deterministic) — any quoted string must appear in a source review
   **exactly**. A quote that does not is removed (`fabricated_quote`), and so is a
   near-match such as reworded or re-spelled text (`inexact_quote`). This applies
   to merchant edits too.
2. **Claims** — each sentence's factual claims are scored. Only `UNSUPPORTED`
   removes the sentence. Measurable attributes (dimensions, weight, materials,
   care instructions, counts, prices) may come only from the product spec.

The result is stored server-side as `verification` on the optimization and is
never writable through the API:

```json
{
  "version": 1,
  "status": "verified",
  "judge_model": "gpt-4o",
  "judge_runs_ok": 1,
  "verified_at": "2026-09-23T10:00:00Z",
  "source_review_ids": [101, 102],
  "widgets": {
    "features": {
      "status": "verified",
      "content_hash": "3f2a…",
      "judge_runs_ok": 1,
      "verified_at": "2026-09-23T10:00:00Z",
      "removed": [{"sentence": "Waterproof to one metre.", "reason": "unsupported_claim"}],
      "claims": [{"text": "…", "verdict": "SUPPORTED_REVIEWS", "source_review_ids": [101]}],
      "quotes": [{"text": "…", "verdict": "EXACT", "review_id": 102}],
      "source_review_ids": [101, 102]
    }
  }
}
```

| Widget status | Meaning | Blocks publish |
|---|---|---|
| `verified` | Every claim traced to a review or the spec | No |
| `insufficient_evidence` | Passed the check but fell under the widget's content floor | No |
| `pending` | A widget was edited or queued for a re-check and the answer has not come back | Yes |
| `unverified` | The check failed or was unavailable (no evidence, checker down, unreadable widget shape), or the text changed after it was checked | Yes |

The top-level `judge_runs_ok` is the lowest of the per-widget counts, so a `0`
means at least one widget the checker never scored. It is diagnostic only —
publishing is gated on `status`, not on this number.

`content_hash` binds the report to the exact text that was checked. Any later
change to a widget invalidates it, which is what makes an un-rechecked edit
unpublishable.

## Content rules

Generated text follows the store's content policy, `ppo_content` in
[review settings](./settings.md#product-page-content-policy-ppo_content):

- **Banned topics** — on by default for every store: price and value for money,
  promotions and discounts, shipping/delivery/stock, customer service and
  returns, and other retailers. Generated sentences, FAQ items and quotes that
  touch one are dropped. Opt out per topic by removing it from `banned_topics`.
- **Banned terms** — up to 25 words or short phrases the copy must never use.
  Matched as whole words, plus simple plurals and verb endings (`order` also
  matches `in order to`).
- **Enabled widgets** — blocks the store publishes. Disabled blocks are not
  charged on regenerate and are left off the live page.

Other rules applied to every generation:

- **One drawback per page.** At most one sentence or FAQ item that raises a
  drawback, limitation or caveat survives across the page.
- **Evidence floors.** With 1–2 approved reviews, the reviews summary and FAQ
  are not generated (the product features and top review still are). The page
  shows up to 5 items per list (features, highlights, FAQ). Products with
  fewer than 10 approved reviews ask for up to 4 FAQ questions and are never
  padded, and with fewer than 10 the copy never claims "many" or "most"
  customers. Exact review counts are never stated.
- **Names.** Reviewer names appear only as "First L." (for example "Linda G."),
  resolved from the review at publish time, and never inside generated prose.

These rules act on the **next** generation only — existing drafts and live pages
do not change until you regenerate them.

## Discard

**`DELETE /api/v1/products/:product_id/optimization`**

## Statuses

| Status | Meaning |
|--------|---------|
| `pending` | Processing (async job running) |
| `draft` | Generated, ready for review |
| `approved` | Merchant approved, ready to publish |
| `published` | Live on Shopify storefront |
| `failed` | Generation failed (check `error_message`) |
| `discarded` | Merchant discarded |

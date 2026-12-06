# Products API

List products, look up by Shopify ID, and view performance metrics.

> **Plan note:** the `optimization_status`, `last_optimized_at`, and any `optimization`-prefixed fields on product responses may be `null` or absent for stores without the `product_pages` entitlement. Those fields are populated by the AI product pages workflow. **Better** and **Studio** include it; on legacy plans (no longer sold), it is available on Growth and above, and on legacy Pro and Enterprise. The **Free** plan does not include `product_pages`, so those fields stay null on Free and on cancelled stores.

**Review groups:** when a product is an active member of a Review Group (requires the `:review_groups` entitlement — included on every plan, Free and every legacy plan included), Shopify carries a small `betterreviews.display_group_id` metafield on the product pointing at the shop-level `group_summary_<store_id>_<group_id>` aggregate. Per-product `summary` stays untouched. See `marketing/src/pages/docs/api/metafields.astro` for the full schema.

**Deleted products:** when a product is deleted in Shopify we keep the row (reviews still reference it) but mark it inactive. `GET /api/v1/products` returns only active products, so a deleted product disappears from the list. `GET /api/v1/products/:id` and `GET /api/v1/products/lookup/:platform_id` still resolve it. Re-creating the product in Shopify restores it to the list on the next catalog sync (this may lag the `products/create|update` webhook by one sync cycle). Deleted products keep their group membership (see [Review Groups](groups.md) → `product_status`).

**Q&A count on `summary`:** the per-product `betterreviews.summary` metafield carries `qa_count_visible` — the number of approved questions that have at least one approved + published answer for that product. It mirrors the predicate the storefront uses to render the Questions list, so a count badge built from it can never disagree with the rendered panel. Treat `nil` (field absent) and `0` (no qualifying Q&A) as different states — products synced before 2026-05-10 may have nil until the next metafield sync runs.

**Would-recommend % on `summary`:** `would_recommend_pct` (yes ÷ (yes + no) answers to "Would you recommend this product?" on the product's published reviews, rounded down) and `would_recommend_answered` (how many answered). Never derived from star ratings, and separate from a 4–5★ share. Both are absent below 5 answers, and absent everywhere until the storefront feature is switched on.

## List Products

**`GET /api/v1/products`**

**Query parameters:**

| Param | Type | Description |
|-------|------|-------------|
| `search` | string | Search by product title |
| `status` | string | Filter by optimization status |
| `limit` | integer | Page size (default 20) |
| `offset` | integer | Pagination offset |

**Response (200):**
```json
{
  "products": [
    {
      "id": 456,
      "platform_id": "8012345678901",
      "title": "Organic Cotton Sweater",
      "image_url": "https://cdn.shopify.com/...",
      "optimization_status": "published",
      "last_optimized_at": "2026-03-25T10:00:00Z",
      "reviews_count": 42,
      "positive_reviews_count": 38,
      "revenue_t7d": 2500.00,
      "sessions_7d": 350,
      "conv_rate_7d": 3.2
    }
  ],
  "total": 999,
  "limit": 20,
  "offset": 0
}
```

## Get Single Product

**`GET /api/v1/products/:id`**

Returns full product details including current optimization status and metrics.

## Lookup by Shopify ID

**`GET /api/v1/products/lookup/:platform_id`**

Converts a Shopify product ID to the internal BetterReviews product ID. Use this when you have a Shopify product URL and need the ID for optimization or review endpoints.

**Example:**
```bash
curl "https://api.betterreviews.app/api/v1/products/lookup/shopify-8012345678901" \
  -H "X-API-Key: YOUR_API_KEY"
```

**Response (200):**
```json
{"id": 456, "platform_id": "8012345678901"}
```

## Product Status Counts

**`GET /api/v1/products/status-counts`**

Quick overview of product optimization states.

**Response (200):**
```json
{
  "needs_review": 5,
  "published": 120,
  "not_optimized": 850,
  "failed": 2,
  "running": 1,
  "all": 999
}
```

## Review Metrics for Products

**`POST /api/v1/reviews/metrics`**

Get review metrics for specific products by their external IDs.

**Request:**
```json
{
  "product_ids": ["shopify-8012345678901", "shopify-8012345678902"]
}
```

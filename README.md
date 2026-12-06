# BetterReviews plugin for Claude

[BetterReviews](https://betterreviews.app) is a Shopify reviews app that collects detailed product reviews through AI-guided conversations. This plugin connects Claude to your BetterReviews store so you can read and moderate reviews, reply to them, find the best reviews for marketing, record product claims and the reviews that back them, ask customers for marketing permission, and manage AI product page content.

## What's inside

- **MCP server** (`.mcp.json`): the BetterReviews remote MCP server at `https://api.betterreviews.app/api/v1/mcp` (Streamable HTTP). No API key is stored in the plugin; you sign in with Shopify.
- **Skill** (`skills/betterreviews-api`): reference for the BetterReviews REST API and MCP tools, so Claude knows which tool or endpoint to use and how its limits work.

The plugin runs no local code and sends data only to `api.betterreviews.app`, and only when Claude calls a BetterReviews tool.

## Requirements

A Shopify store with the BetterReviews app installed. Only the store owner can grant Read & Write access; staff accounts get Read only.

## Install

**Claude (claude.ai, Desktop, Cowork):** add BetterReviews from the plugin directory.

**Claude Code:**

```
/plugin marketplace add betterreviews/betterreviews-claude-plugin
/plugin install betterreviews@betterreviews
```

## Sign in

1. After installing, Claude shows BetterReviews as needing sign-in. In Claude Code, run `/mcp`, select `betterreviews`, and choose **Authenticate**.
2. On the BetterReviews page, enter your store (its `.myshopify.com` address or website).
3. Sign in with Shopify. No new app permissions are requested.
4. Choose **Read only** or **Read & Write**.

To disconnect, use **Settings → Integrations → Connected apps** in the BetterReviews app, or your Claude connector settings.

## Links

- Documentation: https://betterreviews.app/docs/api/mcp
- Privacy policy: https://betterreviews.app/privacy
- Terms: https://betterreviews.app/terms
- Support: support@betterreviews.app

## For maintainers

The skill is copied from the BetterReviews monorepo. To refresh it from `origin/main`:

```
rm -rf skills/betterreviews-api
git -C /path/to/betterreviews fetch origin main
git -C /path/to/betterreviews archive origin/main skills/betterreviews-api | tar -x -C .
```

Then review the diff, bump `version` in `.claude-plugin/plugin.json` and `.cursor-plugin/plugin.json`, run `claude plugin validate .`, and commit.

## License

MIT. See [LICENSE](LICENSE).

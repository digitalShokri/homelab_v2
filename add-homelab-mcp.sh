#!/bin/bash
# Run on the Mac: adds the homelab Firecrawl + SearXNG MCP servers to Claude Desktop
set -euo pipefail
CONFIG="$HOME/Library/Application Support/Claude/claude_desktop_config.json"
SERVER="192.168.1.241"

# The MCP servers run with npx, so Node.js is required
NPX="$(command -v npx || true)"
if [ -z "$NPX" ]; then
  echo "Node.js not found. Install it first (https://nodejs.org or: brew install node), then rerun." >&2
  exit 1
fi

mkdir -p "$(dirname "$CONFIG")"
[ -f "$CONFIG" ] && cp "$CONFIG" "$CONFIG.bak.$(date +%s)" && echo "Backup saved next to the config."

CONFIG="$CONFIG" SERVER="$SERVER" NPX="$NPX" node -e '
const fs = require("fs");
const { CONFIG, SERVER, NPX } = process.env;
let cfg = {};
if (fs.existsSync(CONFIG) && fs.readFileSync(CONFIG, "utf8").trim()) {
  try { cfg = JSON.parse(fs.readFileSync(CONFIG, "utf8")); }
  catch (e) { console.log("Existing config was invalid JSON (" + e.message + "); starting fresh. Old file is in the backup."); }
}
cfg.mcpServers = cfg.mcpServers || {};
cfg.mcpServers.firecrawl = {
  command: NPX, args: ["-y", "firecrawl-mcp"],
  env: { FIRECRAWL_API_URL: `http://${SERVER}:3003`, FIRECRAWL_API_KEY: "self-hosted" }
};
cfg.mcpServers.searxng = {
  command: NPX, args: ["-y", "mcp-searxng"],
  env: { SEARXNG_URL: `http://${SERVER}:8081` }
};
fs.writeFileSync(CONFIG, JSON.stringify(cfg, null, 2) + "\n");
console.log("Updated " + CONFIG);
'

# Check the homelab answers from this Mac
curl -s -m 5 -o /dev/null "http://$SERVER:8081/healthz" && echo "SearXNG reachable" || echo "WARNING: SearXNG not reachable at $SERVER:8081"
curl -s -m 5 -o /dev/null "http://$SERVER:3003/" && echo "Firecrawl reachable" || echo "WARNING: Firecrawl not reachable at $SERVER:3003"
echo "Now quit Claude Desktop completely (Cmd+Q) and reopen it."

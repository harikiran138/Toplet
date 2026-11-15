#!/bin/bash
# Run right AFTER `local/sync-agents.sh <this repo>`: renames the few agent-module symbols that collide with names
# already used by Atoll itself, in the synced copies only (the standalone AtollAgents/ sources are not touched).
#   UsageSnapshot  (agents' cost/context snapshot)  ->  AgentUsageSnapshot   (Atoll has managers/LLMUsage UsageSnapshot)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
files=$(grep -rlw "UsageSnapshot" "$ROOT/Toplet/managers/Agents" "$ROOT/Toplet/components/Notch/Agents" 2>/dev/null || true)
if [ -z "$files" ]; then echo "agents-compat: no UsageSnapshot to rename"; else
  for f in $files; do perl -pi -e 's/\bUsageSnapshot\b/AgentUsageSnapshot/g' "$f"; done
  echo "agents-compat: UsageSnapshot -> AgentUsageSnapshot in $(echo "$files" | wc -l | tr -d ' ') files"
fi

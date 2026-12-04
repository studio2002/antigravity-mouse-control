#!/bin/bash
set -euo pipefail

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# GUI-launched Antigravity may inherit only the system PATH.
export PATH="${PATH:-/usr/bin:/bin}:/opt/homebrew/bin:/usr/local/bin"
if command -v node >/dev/null 2>&1; then
  exec node "$script_dir/computer-use-mcp.mjs" "$@"
fi

# Also handle versioned Homebrew installs that are not linked into PATH.
for node_path in /opt/homebrew/opt/node{,@*}/bin/node /usr/local/opt/node{,@*}/bin/node; do
  if [[ -x "$node_path" ]]; then
    exec "$node_path" "$script_dir/computer-use-mcp.mjs" "$@"
  fi
done

echo "Node.js was not found. Install Node.js or add it to Antigravity's PATH." >&2
exit 127

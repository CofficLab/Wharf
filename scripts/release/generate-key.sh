#!/bin/bash
# 一次性创建 Wharf 自己的 Sparkle EdDSA 密钥对，并把私钥导出到仓库之外。
#
# 用法:
#   scripts/release/generate-key.sh [导出路径]
# 默认导出到 ~/.config/wharf/sparkle-ed-private.key（权限 600）。
# Sparkle 会把手写私钥存进登录 keychain（account: ed25519-wharf）；
# 若 keychain 里已有该 account 的密钥，本脚本只做导出，不会覆盖。
set -euo pipefail

OUT="${1:-$HOME/.config/wharf/sparkle-ed-private.key}"
ACCOUNT="ed25519-wharf"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=sparkle-tools.sh
source "$SCRIPT_DIR/sparkle-tools.sh"
ensure_sparkle_tools

mkdir -p "$(dirname "$OUT")"

public_key="$("$SPARKLE_BIN_DIR/generate_keys" --account "$ACCOUNT" 2>&1 | tee /dev/stderr | sed -n 's/^ *<string>\(.*\)<\/string>$/\1/p')" || true
if [[ -z "$public_key" ]]; then
    public_key="$("$SPARKLE_BIN_DIR/generate_keys" --account "$ACCOUNT" -p 2>/dev/null | tr -d '[:space:]')"
fi
[[ -n "$public_key" ]] || { echo "cannot read the public key from generate_keys" >&2; exit 1; }

"$SPARKLE_BIN_DIR/generate_keys" --account "$ACCOUNT" -x "$OUT" >/dev/null
chmod 600 "$OUT"

cat <<EOF

Private key: $OUT
Public key (SUPublicEDKey): $public_key

Next steps:
  1. Keep the private key out of the repository and out of CI logs.
  2. Add it as the repository secret SPARKLE_PRIVATE_KEY_WHARF (the whole file content, single line).
  3. Make sure WharfApp/Wharf-Info.plist SUPublicEDKey equals the public key above.
     Rotating this key means every already-installed copy stops accepting updates,
     so only rotate before the first public release or when you accept that cost.
EOF

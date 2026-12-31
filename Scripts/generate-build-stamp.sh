#!/bin/sh
# Writes BuildStamp.swift with the short git commit this build was made from.
set -eu

out="${SCRIPT_OUTPUT_FILE_0:-}"
if [ -z "$out" ]; then
  echo "SCRIPT_OUTPUT_FILE_0 is not set" >&2
  exit 1
fi
mkdir -p "$(dirname "$out")"

commit=""
if command -v git >/dev/null 2>&1; then
  commit=$(git -C "${SRCROOT:-.}" rev-parse --short HEAD 2>/dev/null || true)
fi
case "$commit" in
  *[!0-9A-Fa-f]*) commit="" ;;
esac

cat > "$out" << EOF
enum BuildStamp {
    /// Short git commit, or empty when the build was made without a git checkout.
    static let commit = "$commit"
}
EOF

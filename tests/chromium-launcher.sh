#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_root="$(mktemp -d)"
trap 'rm -rf "$test_root"' EXIT

cp "$repo_root/playwright/chromium-launcher" "$test_root/chrome"
cat > "$test_root/readlink" <<'SH'
#!/bin/sh
test "$1" = /proc/thread-self/exe || exit 1
printf '%s\n' "$TEST_EXECUTABLE"
SH
cat > "$test_root/chrome.bin" <<'SH'
#!/bin/sh
printf '<%s>\n' "$@"
exit "${TEST_EXIT_STATUS:-0}"
SH
chmod +x "$test_root/chrome" "$test_root/chrome.bin" "$test_root/readlink"
export PATH="$test_root:$PATH"

for executable in /usr/bin/readlink /run/rosetta/rosetta; do
  actual="$(TEST_EXECUTABLE="$executable" "$test_root/chrome" '--example=two words' '')"
  test "$actual" = $'<--example=two words>\n<>'
done
actual="$(TEST_EXECUTABLE=/usr/bin/qemu-x86_64 "$test_root/chrome" '--example=two words' '')"
test "$actual" = $'<--no-zygote>\n<--example=two words>\n<>'

status=0
TEST_EXECUTABLE=/usr/bin/qemu-x86_64 TEST_EXIT_STATUS=42 "$test_root/chrome" >/dev/null || status=$?
test "$status" = 42
echo 'Chromium launcher checks passed.'

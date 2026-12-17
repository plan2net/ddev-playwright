#!/usr/bin/env bash
set -euo pipefail

# DDEV v1.25.6+ forwards host CI into the web container; clear it so the smoke
# test verifies our --ci flag independently of the runner environment.
unset CI

trap 'echo "smoke.sh failed at line ${LINENO}: ${BASH_COMMAND}" >&2' ERR

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
bash "$repo_root/tests/chromium-launcher.sh"
database="${1:-mariadb:11.8}"
https_port="${2:-443}"

case "$database" in
  mariadb:*|mysql:*) database_family=mysql; database_client=mariadb ;;
  postgres:*) database_family=postgres; database_client=psql ;;
  *) echo "Unsupported test database: ${database}" >&2; exit 1 ;;
esac

project_name="ddev-playwright-test-${database_family}-$$"
test_root="$(mktemp -d "${TMPDIR:-/tmp}/${project_name}.XXXXXX")"

cleanup() {
  ddev delete -Oy "$project_name" >/dev/null 2>&1 || true
  rm -rf "$test_root"
}
trap cleanup EXIT

cd "$test_root"
ddev config \
  --project-name "$project_name" \
  --project-type php \
  --database "$database" \
  --docroot . \
  --router-https-port "$https_port" \
  --additional-hostnames "${project_name}-testing,${project_name}-brand"
ddev add-on get "$repo_root"
test ! -e .ddev/commands/web/playwright-ui
for command in approve install reference report test; do
  test -x ".ddev/commands/web/playwright-${command}"
done
PW_TEST_DIR=tests/browser PLAYWRIGHT_INITIALIZE=1 .ddev/playwright/configure --setup native
# shellcheck disable=SC1091
source .ddev/.env.playwright
expected_version="$PLAYWRIGHT_VERSION"
test "$expected_version" = "$(.ddev/playwright/latest)"
test "$PW_TEST_DIR" = tests/browser
test -f .ddev/playwright/commands.md
grep -q '#ddev-generated' .ddev/playwright/commands.md
test -f "$PW_TEST_DIR/package.json"
test -f "$PW_TEST_DIR/playwright.config.js"
grep -q '"type": "module"' "$PW_TEST_DIR/package.json"
! grep -q 'ignoreHTTPSErrors' "$PW_TEST_DIR/playwright.config.js"
grep -qx 'node_modules/' "$PW_TEST_DIR/.gitignore"
ddev playwright-configure linux/arm64
grep -q 'platform: linux/arm64' .ddev/docker-compose.playwright-platform.yaml
ddev playwright-configure native
grep -qx 'services: {}' .ddev/docker-compose.playwright-platform.yaml

mkdir -p "$PW_TEST_DIR/tests"
cat > index.html <<'HTML'
<h1>DDEV Playwright target</h1>
HTML
cat > "$PW_TEST_DIR/tests/smoke.spec.js" <<'JS'
import { test, expect } from '@playwright/test'

test('launches a browser in the sidecar', async ({ page }) => {
  expect(process.env.PW_TEST_CONNECT_WS_ENDPOINT).toBe('ws://playwright:3000/')
  const hostnames = process.env.DDEV_HOSTNAME.split(',')
  expect(hostnames).toHaveLength(3)

  for (const hostname of hostnames) {
    await page.goto(`https://${hostname}:${process.env.DDEV_ROUTER_HTTPS_PORT}`)
    await expect(page.getByRole('heading')).toHaveText('DDEV Playwright target')
  }
})
JS
cat > "$PW_TEST_DIR/tests/reference.spec.js" <<'JS'
import { test, expect } from '@playwright/test'

test('regenerates its reference image', async ({ page }) => {
  await page.goto(process.env.DDEV_PRIMARY_URL)
  await expect(page).toHaveScreenshot('reference.png')
})
JS

ddev start -y
ddev playwright-install
grep -q "\"@playwright/test\": \"${expected_version}\"" "$PW_TEST_DIR/package.json"
test "$(ddev exec --service web printenv DDEV_DATABASE)" = "$database"
test "$(ddev exec --service web printenv DDEV_DATABASE_FAMILY)" = "$database_family"
ddev exec --service web command -v "$database_client"

if [ "$database_family" = mysql ]; then
  test "$(ddev exec --service web mariadb -hdb -udb -pdb db -Nse 'CREATE TEMPORARY TABLE playwright_smoke (value INT); INSERT INTO playwright_smoke VALUES (1); SELECT value FROM playwright_smoke;')" = 1
else
  test "$(ddev exec --service web env PGPASSWORD=db psql -hdb -Udb -ddb -Atqc 'CREATE TEMPORARY TABLE playwright_smoke (value INT); INSERT INTO playwright_smoke VALUES (1); SELECT value FROM playwright_smoke;')" = 1
fi

ddev playwright-test tests/smoke.spec.js --browser=all --workers=3 --reporter=html
ddev exec printenv PW_TEST_CONNECT_WS_ENDPOINT | grep -qx 'ws://playwright:3000/'
ddev exec printenv PW_TEST_CONNECT_EXPOSE_NETWORK | grep -qx '\*'
ddev exec --dir "/var/www/html/${PW_TEST_DIR}" \
  ./node_modules/.bin/playwright test tests/smoke.spec.js --browser=all --reporter=line
version_output="$(ddev playwright-upgrade)"
echo "$version_output"
grep -q "image=${expected_version} package=${expected_version} installed=${expected_version}" <<< "$version_output"

ddev playwright-reference tests/reference.spec.js --reporter=line
reference_image="$(find "$PW_TEST_DIR/tests" -path '*-snapshots/reference*.png' -print -quit)"
test -n "$reference_image"
reference_hash="$(cksum "$reference_image")"
printf '<h1>DDEV Playwright changed target</h1>\n' > index.html
ddev playwright-reference tests/reference.spec.js --reporter=line
test "$reference_hash" != "$(cksum "$reference_image")"

approved_hash="$(cksum "$reference_image")"
printf '<h1>DDEV Playwright approved target</h1>\n' > index.html
if ddev playwright-test tests/reference.spec.js --reporter=line; then
  echo "Expected the changed screenshot test to fail." >&2
  exit 1
fi
ddev playwright-approve
test "$approved_hash" != "$(cksum "$reference_image")"
ddev playwright-test tests/reference.spec.js --reporter=line --trace=on

report_url="$(ddev playwright-report --print-url)"
test "$report_url" = "https://${project_name}.ddev.site:9323"
ddev playwright-report > report-server.log 2>&1 &
report_command=$!
report_ready=0
for _ in {1..20}; do
  if report_html="$(curl -sSf "${report_url}/" 2>/dev/null)"; then
    if [[ "$report_html" == *'<title>Playwright Test Report</title>'* ]]; then
      report_ready=1
      break
    fi
  fi
  sleep 0.5
done

if [ "$report_ready" -ne 1 ]; then
  ddev logs playwright >&2
  exit 1
fi

curl -fsS "http://${project_name}.ddev.site:9324/" | grep '<title>Playwright Test Report</title>' > /dev/null
ddev exec pkill -f '^node .*playwright show-report '
wait "$report_command" || true

# Check real UI data over WebSocket and a saved trace through the HTTPS routes.
# UI initialization can clean test-results, so keep the trace outside that directory.
trace_file="$(find "$PW_TEST_DIR/test-results" -name trace.zip -print -quit)"
cp "$trace_file" "$PW_TEST_DIR/viewer-trace.zip"
ddev playwright-test --ui tests/smoke.spec.js > ui-server.log 2>&1 &
ui_command=$!
ddev playwright-test show-trace viewer-trace.zip > trace-server.log 2>&1 &
trace_command=$!
for viewer in ui trace; do
  port=3000
  if [ "$viewer" = trace ]; then port=9325; fi
  ready=0
  for _ in {1..30}; do
    if curl -fLsS "https://${project_name}.ddev.site:${port}/" > "${viewer}.html" 2>/dev/null; then
      ready=1
      break
    fi
    sleep 0.5
  done
  test "$ready" = 1
  grep -q Playwright "${viewer}.html"
done
cat > "$PW_TEST_DIR/check-viewers.mjs" <<'JS'
import { chromium } from '@playwright/test'
const browser = await chromium.connect(process.env.PW_TEST_CONNECT_WS_ENDPOINT)
const page = await browser.newPage()
try {
  const base = process.env.DDEV_PRIMARY_URL_WITHOUT_PORT
  await page.goto(base + ':3000')
  await page.getByText('smoke.spec.js', { exact: false }).first().waitFor()
  await page.goto(base + ':9325')
  await page.getByText('toHaveScreenshot', { exact: false }).first().waitFor()
} catch (error) {
  console.error(page.url())
  console.error(await page.locator('body').innerText())
  throw error
} finally {
  await browser.close()
}
JS
ddev exec --dir "/var/www/html/${PW_TEST_DIR}" node check-viewers.mjs
ddev exec pkill -f '^node .*playwright (test --ui|show-trace)'
wait "$ui_command" || true
wait "$trace_command" || true

# A toolkit dispatcher must remain intact, and aliases must pass CI and arguments.
mkdir -p .ddev/commands/web
printf 'test-version\n' > .ddev/playwright-toolkit.version
cat > .ddev/commands/web/playwright <<'SH'
#!/usr/bin/env bash
set -eu
test "$PWD" = /var/www/html
printf 'toolkit CI=%s args=%s\n' "${CI:-}" "$*"
SH
chmod +x .ddev/commands/web/playwright
ddev playwright-test --ci smoke --skip-build | grep -qx 'toolkit CI=1 args=test smoke --skip-build'
ddev playwright-test --ui smoke | grep -qx 'toolkit CI= args=ui smoke'
ddev playwright-test smoke --ui --grep 'two words' | grep -qx 'toolkit CI= args=ui smoke --grep two words'
ddev playwright-test ui smoke | grep -qx 'toolkit CI= args=ui smoke'
ddev playwright-reference smoke | grep -qx 'toolkit CI= args=test smoke --update-snapshots=all'
ddev playwright-report | grep -qx 'toolkit CI= args=show-report'
ddev playwright doctor | grep -qx 'toolkit CI= args=doctor'

ddev add-on remove playwright
test -f .ddev/commands/web/playwright

echo "DDEV Playwright smoke test passed (${database})."

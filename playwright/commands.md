<!-- #ddev-generated -->
# DDEV Playwright commands

## Setup and upgrades

These commands are only needed during installation or when changing the setup:

| Command                                                        | Purpose                                                                                                                     |
|----------------------------------------------------------------|-----------------------------------------------------------------------------------------------------------------------------|
| `ddev playwright-install [npm arguments]`                      | Install the test directory's npm dependencies in the web container. Run it after installation and after dependency changes. |
| `ddev playwright-configure [native\|linux/amd64\|linux/arm64]` | Change the Playwright container architecture.                                                                               |
| `ddev playwright-configure --setup`                            | Repeat the installer questions, including the test directory, initialization, version, and architecture.                    |
| `ddev playwright-upgrade`                                      | Show the configured, installed, and package Playwright versions.                                                            |
| `ddev playwright-upgrade latest`                               | Upgrade the container and package to the current npm `latest` version.                                                      |
| `ddev playwright-upgrade 1.63.0`                               | Upgrade or downgrade to a specific Playwright version.                                                                      |

## Regular use

| Command                                 | Purpose                                                                                                     |
|-----------------------------------------|-------------------------------------------------------------------------------------------------------------|
| `ddev playwright-test [arguments]`      | Run Playwright tests. Arguments are passed to `playwright test`.                                            |
| `ddev playwright-test --ci`             | Run the tests with `CI=1`.                                                                                  |
| `ddev playwright-test --ui [arguments]` | Start Playwright UI mode and print its browser URL.                                                         |
| `ddev playwright-report`                | Serve the latest HTML report until Ctrl-C. `--print-url` prints its URL.                                    |
| `ddev playwright-reference [arguments]` | Regenerate every reference image reached by the selected tests, including references for failed assertions. |
| `ddev playwright-approve`               | Copy actual screenshots from the last failed run over their matching references without rerunning tests.    |

When the TYPO3 toolkit is installed, test, reference, UI and report commands delegate to `ddev playwright`, including its preparation and cleanup. All toolkit commands remain available.

Viewers use the project's primary HTTPS hostname: UI on port 3000, reports on 9323, and traces on 9325, matching the TYPO3 toolkit. The corresponding HTTP ports are 3001, 9324, and 9326.

When using the TYPO3 toolkit, keep its port mappings and replace `.ddev/config.playwright-viewers.yaml` with a comment-only file without the generated marker. This prevents duplicate ports and preserves the choice during add-on updates.

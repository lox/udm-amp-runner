#!/usr/bin/env bash
# Runs the package's lifecycle and guard tests in a sandbox with a stub
# systemctl, so nothing touches the host's systemd or /data.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
scripts=("${repo}"/install.sh "${repo}"/build/package.sh "${repo}"/package/*.sh "${repo}"/package/bin/* "${repo}"/tests/run.sh "${repo}"/.buildkite/release)
bash -n "${scripts[@]}"
shellcheck -x "${scripts[@]}"

failures=0
fail() {
	echo "FAIL: $*" >&2
	failures=$((failures + 1))
}

# mode prints a file's permission bits with GNU (Linux) or BSD (macOS) stat.
mode() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }

sandbox="$(mktemp -d)"
trap 'rm -rf "${sandbox}"' EXIT

# Stub systemctl: log every call; report the runner inactive.
mkdir -p "${sandbox}/stubs"
cat > "${sandbox}/stubs/systemctl" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${sandbox}/systemctl.log"
case "\$1" in is-active) exit 3 ;; esac
EOF
chmod +x "${sandbox}/stubs/systemctl"
export PATH="${sandbox}/stubs:${PATH}"

root="${sandbox}/data/amp-runner"
export PACKAGE_ROOT="${root}" SYSTEMD_UNIT_DIR="${sandbox}/etc/systemd/system" ON_BOOT_DIR="${sandbox}/data/on_boot.d"
mkdir -p "${SYSTEMD_UNIT_DIR}" "${ON_BOOT_DIR}"
"${repo}/build/package.sh" "${sandbox}/dist" >/dev/null

# Install: the unit is a regular file in /etc, enabled, with a boot hook, and
# credentials are private.
sh "${repo}/install.sh" "${sandbox}/dist/udm-amp-runner.tgz" > "${sandbox}/install.out"
unit="${SYSTEMD_UNIT_DIR}/amp-runner.service"
[[ -f "${unit}" && ! -L "${unit}" ]] || fail "unit is not a regular file in ${SYSTEMD_UNIT_DIR}"
cmp -s "${unit}" "${repo}/package/amp-runner.service" || fail "installed unit differs from the package"
grep -qx 'enable amp-runner.service' "${sandbox}/systemctl.log" || fail "unit was not enabled"
[[ -x "${ON_BOOT_DIR}/20-amp-runner.sh" ]] || fail "boot hook missing"
[[ "$(mode "${root}/credentials")" == 700 ]] || fail "credentials dir is not 0700"
grep -q 'credential set amp-api-key' "${sandbox}/install.out" || fail "install did not ask for the Amp token"
grep -q '^restart' "${sandbox}/systemctl.log" && fail "install started the runner without a token"

# Reinstall over a symlinked unit and edited settings: the symlink becomes a
# regular file, settings survive, and new settings are appended.
rm -f "${unit}"
ln -s "${root}/amp-runner.service" "${unit}"
sed -i.bak -e 's/^RUNNER_ID=.*/RUNNER_ID="custom-id"/' -e '/^BACKUP_KEEP=/d' "${root}/amp-runner-env"
printf 'secret-token\n' | "${root}/manage.sh" credential set amp-api-key >/dev/null
sh "${repo}/install.sh" "${sandbox}/dist/udm-amp-runner.tgz" >/dev/null
[[ -f "${unit}" && ! -L "${unit}" ]] || fail "symlinked unit was not replaced"
grep -qx 'RUNNER_ID="custom-id"' "${root}/amp-runner-env" || fail "existing settings were overwritten"
grep -qx 'BACKUP_KEEP="10"' "${root}/amp-runner-env" || fail "new setting was not appended"
grep -qx 'restart amp-runner.service' "${sandbox}/systemctl.log" || fail "install with a token did not start the runner"
[[ "$(cat "${root}/credentials/amp-api-key")" == secret-token ]] || fail "credential not saved without its newline"

# run.sh: the Amp token reaches Amp's private profile, never the environment
# that agent commands inherit.
mkdir -p "${root}/home/.amp/bin"
cat > "${root}/home/.amp/bin/amp" <<EOF
#!/usr/bin/env bash
env > "${sandbox}/amp.env"
echo "\$*" > "${sandbox}/amp.args"
pwd > "${sandbox}/amp.pwd"
EOF
chmod +x "${root}/home/.amp/bin/amp"
printf 'unifi-key' | "${root}/manage.sh" credential set unifi-api-key >/dev/null
AMP_RUNNER_ROOT="${root}" AMP_API_KEY=leaked UNIFI_API_KEY=leaked "${root}/run.sh" >/dev/null
grep -q -e secret-token -e leaked -e unifi-key "${sandbox}/amp.env" && fail "a credential reached the runner environment"
[[ "$(jq -r '."apiKey@https://ampcode.com/"' "${root}/home/.local/share/amp/secrets.json")" == secret-token ]] || fail "secrets.json lacks the token"
[[ "$(mode "${root}/home/.local/share/amp/secrets.json")" == 600 ]] || fail "secrets.json is not 0600"
grep -qx -- '--no-tui --runner-id custom-id --no-remote-control-terminal' "${sandbox}/amp.args" || fail "unexpected amp args: $(cat "${sandbox}/amp.args")"
[[ "$(cat "${sandbox}/amp.pwd")" == "${root}/workspace" ]] || fail "runner did not start in the workspace"
cmp -s "${root}/workspace/AGENTS.md" "${repo}/package/runner-AGENTS.md" || fail "AGENTS.md not installed"

# udm-restart refuses without --confirm and for services outside the list.
: > "${sandbox}/systemctl.log"
for args in "unifi" "tailscaled --confirm" "unifi unifi-core --confirm" "unifi --confirm extra"; do
	# shellcheck disable=SC2086 # split the argument list on purpose
	if "${root}/bin/udm-restart" ${args} 2>/dev/null; then fail "udm-restart accepted: ${args}"; fi
done
[[ -s "${sandbox}/systemctl.log" ]] && fail "a refused udm-restart called systemctl"
"${root}/bin/udm-restart" unifi --confirm >/dev/null || true
grep -qx 'restart unifi.service' "${sandbox}/systemctl.log" || fail "confirmed udm-restart did not restart unifi"

# udm-api refuses writes without --confirm, and the API key never reaches
# curl's command line.
cat > "${sandbox}/stubs/curl" <<EOF
#!/usr/bin/env bash
echo "\$*" >> "${sandbox}/curl.log"
out=""; while [[ \$# -gt 0 ]]; do [[ "\$1" == --output ]] && out="\$2"; shift; done
[[ -n "\${out}" && "\${out}" != /dev/null ]] && echo '{"data":[]}' > "\${out}"
printf 200
EOF
chmod +x "${sandbox}/stubs/curl"
if AMP_RUNNER_ROOT="${root}" "${root}/bin/udm-api" -X POST /v1/sites 2>/dev/null; then fail "udm-api POST ran without --confirm"; fi
[[ -e "${sandbox}/curl.log" ]] && fail "refused udm-api called curl"
AMP_RUNNER_ROOT="${root}" "${root}/bin/udm-api" /v1/sites >/dev/null || fail "udm-api GET failed"
grep -q 'proxy/network/integration/v1/sites' "${sandbox}/curl.log" || fail "udm-api did not call the integration API"
grep -q unifi-key "${sandbox}/curl.log" && fail "API key appeared on curl's command line"

if [[ "${failures}" -gt 0 ]]; then
	echo "${failures} check(s) failed" >&2
	exit 1
fi
echo "All checks passed"

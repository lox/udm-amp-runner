#!/usr/bin/env bash
# Starts the Amp runner. amp-runner.service runs this; use manage.sh instead of
# running it by hand.
set -euo pipefail

readonly root="${AMP_RUNNER_ROOT:-/data/amp-runner}"
readonly credentials_dir="${root}/credentials"
readonly workspace="${root}/workspace"
export HOME="${root}/home"
export AMP_HOME="${HOME}/.amp"
readonly amp_data_dir="${HOME}/.local/share/amp"
readonly amp_secrets_file="${amp_data_dir}/secrets.json"

# Agent shell commands inherit this process's environment, so no credential
# may live in it. Helpers read credentials from ${credentials_dir} instead.
unset AMP_API_KEY UNIFI_API_KEY UNIFI_USERNAME UNIFI_PASSWORD

# shellcheck source=package/amp-runner-env
. "${root}/amp-runner-env"

[[ "${RUNNER_ID:-}" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*$ ]] || {
	echo "Amp Runner: set RUNNER_ID in ${root}/amp-runner-env" >&2
	exit 1
}

test -s "${credentials_dir}/amp-api-key" || {
	echo "Amp Runner: run '${root}/manage.sh credential set amp-api-key' first" >&2
	exit 1
}

install -d -m 0700 "${HOME}" "${workspace}"
if [[ ! -e "${workspace}/AGENTS.md" ]]; then
	cp "${root}/runner-AGENTS.md" "${workspace}/AGENTS.md"
fi

if [[ ! -x "${AMP_HOME}/bin/amp" ]]; then
	echo "Amp Runner: installing Amp CLI"
	curl -fsSL https://ampcode.com/install.sh | bash
fi

# Persist authentication in Amp's private profile instead of exporting it to
# the runner and every command the runner starts.
install -d -m 0700 "${amp_data_dir}"
umask 077
jq -Rs 'rtrimstr("\n") | {"apiKey@https://ampcode.com/": .}' < "${credentials_dir}/amp-api-key" > "${amp_secrets_file}.tmp"
mv "${amp_secrets_file}.tmp" "${amp_secrets_file}"
umask 022

args=(--no-tui --runner-id "${RUNNER_ID}")
if [[ "${AMP_REMOTE_CONTROL_TERMINAL:-false}" == true ]]; then
	args+=(--remote-control-terminal)
else
	args+=(--no-remote-control-terminal)
fi

cd "${workspace}"
echo "Amp Runner: starting ${RUNNER_ID} in ${workspace}"
exec "${AMP_HOME}/bin/amp" "${args[@]}"

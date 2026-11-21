#!/usr/bin/env bash
# Installs, updates, and controls the Amp runner on UniFi OS.
set -euo pipefail

PACKAGE_ROOT="${PACKAGE_ROOT:-"$(dirname -- "$(readlink -f -- "$0")")"}"
SYSTEMD_UNIT_DIR="${SYSTEMD_UNIT_DIR:-/etc/systemd/system}"
ON_BOOT_DIR="${ON_BOOT_DIR:-/data/on_boot.d}"
readonly unit=amp-runner.service
readonly hook=20-amp-runner.sh
readonly credentials_dir="${PACKAGE_ROOT}/credentials"
readonly credential_names="amp-api-key unifi-api-key unifi-username unifi-password"

usage() {
	cat >&2 <<EOF
Usage: $0 <command>

  status                     Show whether the runner is installed and running
  install                    Install and start the runner unless it is running
  install!                   Reinstall the unit and boot hook, then (re)start
  update                     Update the Amp CLI, then restart the runner
  uninstall                  Stop the runner and remove its unit and boot hook
  start | stop | restart     Control amp-runner.service
  on-boot                    Repair the unit and start the runner (boot hook)
  credential set <name>      Read a credential from stdin into ${credentials_dir}
  credential list            Show which credentials are set

Credentials: ${credential_names}
EOF
	exit 2
}

# install_unit copies the unit into ${SYSTEMD_UNIT_DIR} as a regular file. /etc
# is on the persistent overlay root, so systemd can read the unit at boot before
# /data is mounted, and firmware updates keep it. A symlink into /data would be
# unreadable at that point. Removing the destination first also replaces a
# symlink that resolves to the source.
install_unit() {
	local src="${PACKAGE_ROOT}/${unit}" dst="${SYSTEMD_UNIT_DIR}/${unit}"
	if [[ -L "${dst}" || ! -f "${dst}" ]] || ! cmp -s "${src}" "${dst}"; then
		rm -f "${dst}"
		cp "${src}" "${dst}"
	fi
	systemctl daemon-reload
	systemctl enable "${unit}"
}

# install_hook is a fallback for devices that run /data/on_boot.d scripts.
install_hook() {
	if [[ -d "${ON_BOOT_DIR}" ]]; then
		install -m 0755 "${PACKAGE_ROOT}/on-boot.sh" "${ON_BOOT_DIR}/${hook}"
	fi
}

prepare_dirs() {
	install -d -m 0700 "${credentials_dir}" "${PACKAGE_ROOT}/home" "${PACKAGE_ROOT}/workspace" "${PACKAGE_ROOT}/backups"
}

# start_if_configured <start|restart>
start_if_configured() {
	if [[ -s "${credentials_dir}/amp-api-key" ]]; then
		systemctl "$1" "${unit}"
		echo "Amp runner started; check it with '$0 status'"
	else
		echo "Set the Amp access token, then start the runner:"
		echo "  $0 credential set amp-api-key"
		echo "  $0 start"
	fi
}

do_install() {
	prepare_dirs
	install_unit
	install_hook
	start_if_configured restart
}

do_status() {
	local amp="${PACKAGE_ROOT}/home/.amp/bin/amp"
	if [[ ! -f "${SYSTEMD_UNIT_DIR}/${unit}" ]]; then
		echo "Amp runner is not installed"
		return 1
	fi
	echo "Unit: $(systemctl is-enabled "${unit}" 2>/dev/null || true), $(systemctl is-active "${unit}" 2>/dev/null || true)"
	systemctl show "${unit}" -p MemoryCurrent -p MemoryHigh -p MemoryMax -p NRestarts 2>/dev/null || true
	if [[ -x "${amp}" ]]; then
		echo "Amp CLI: $(HOME="${PACKAGE_ROOT}/home" "${amp}" --version 2>/dev/null || echo unknown)"
	else
		echo "Amp CLI: not installed yet (the runner installs it on start)"
	fi
	credential_list
}

do_update() {
	echo "Updating Amp CLI"
	install -d -m 0700 "${PACKAGE_ROOT}/home"
	curl -fsSL https://ampcode.com/install.sh | HOME="${PACKAGE_ROOT}/home" AMP_HOME="${PACKAGE_ROOT}/home/.amp" bash
	if systemctl is-active --quiet "${unit}"; then
		systemctl restart "${unit}"
		echo "Amp runner restarted"
	fi
}

do_uninstall() {
	systemctl disable --now "${unit}" || true
	rm -f "${SYSTEMD_UNIT_DIR}/${unit}" "${ON_BOOT_DIR}/${hook}"
	systemctl daemon-reload || true
	echo "Removed ${unit}. Credentials, Amp profile, and backups remain in ${PACKAGE_ROOT}."
	echo "Delete them with: rm -rf ${PACKAGE_ROOT}"
}

credential_set() {
	local name="${1:-}" value
	[[ "${name}" =~ ^[a-z-]+$ && " ${credential_names} " == *" ${name} "* ]] || usage
	if [[ -t 0 ]]; then
		read -rsp "${name}: " value
		echo >&2
	else
		value="$(cat)"
	fi
	value="${value%$'\n'}"
	[[ -n "${value}" ]] || {
		echo "Empty ${name}; nothing saved" >&2
		exit 1
	}
	install -d -m 0700 "${credentials_dir}"
	(
		umask 077
		printf '%s' "${value}" > "${credentials_dir}/${name}.tmp"
	)
	mv "${credentials_dir}/${name}.tmp" "${credentials_dir}/${name}"
	echo "Saved ${name}"
}

credential_list() {
	local name
	for name in ${credential_names}; do
		if [[ -s "${credentials_dir}/${name}" ]]; then
			echo "${name}: set"
		else
			echo "${name}: missing"
		fi
	done
}

case "${1:-}" in
	status) do_status ;;
	install)
		if systemctl is-active --quiet "${unit}"; then
			echo "Amp runner is already installed and running."
			echo "To reinstall the unit and boot hook, run '$0 install!'; to update the Amp CLI, run '$0 update'."
			exit 0
		fi
		do_install
		;;
	install!) do_install ;;
	update) do_update ;;
	uninstall) do_uninstall ;;
	start | stop | restart) systemctl "$1" "${unit}" ;;
	on-boot)
		prepare_dirs
		install_unit
		start_if_configured start
		;;
	credential)
		case "${2:-}" in
			set) credential_set "${3:-}" ;;
			list) credential_list ;;
			*) usage ;;
		esac
		;;
	*) usage ;;
esac

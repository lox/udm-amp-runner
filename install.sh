#!/bin/sh
# Installs or upgrades udm-amp-runner on UniFi OS.
#
#   curl -fsSL https://raw.githubusercontent.com/lox/udm-amp-runner/main/install.sh | sh
#   sh install.sh [latest | <release tag> | <package URL> | <path to udm-amp-runner.tgz>]
set -e

PACKAGE="${1:-latest}"
case "${PACKAGE}" in
  latest) PACKAGE="https://github.com/lox/udm-amp-runner/releases/latest/download/udm-amp-runner.tgz" ;;
  v[0-9]*) PACKAGE="https://github.com/lox/udm-amp-runner/releases/download/${PACKAGE}/udm-amp-runner.tgz" ;;
esac

# PACKAGE_ROOT and ON_BOOT_DIR overrides are for the test suite.
PACKAGE_ROOT="${PACKAGE_ROOT:-/data/amp-runner}"
ON_BOOT_DIR="${ON_BOOT_DIR:-/data/on_boot.d}"
ENV_FILE="${PACKAGE_ROOT}/amp-runner-env"
export PACKAGE_ROOT ON_BOOT_DIR

WORKDIR="$(mktemp -d)"
trap 'rm -rf "${WORKDIR}"' EXIT

case "${PACKAGE}" in
  http://* | https://*) curl -fsSL -o "${WORKDIR}/package.tgz" "${PACKAGE}" ;;
  *) cp "${PACKAGE}" "${WORKDIR}/package.tgz" ;;
esac

# The package ships a default amp-runner-env; keep the user's settings when
# extracting over an existing install.
if [ -f "${ENV_FILE}" ]; then
  cp "${ENV_FILE}" "${WORKDIR}/env.existing"
fi

mkdir -p "${PACKAGE_ROOT}"
tar xzf "${WORKDIR}/package.tgz" -C "${PACKAGE_ROOT}"

if [ -f "${WORKDIR}/env.existing" ]; then
  echo "Keeping your existing ${ENV_FILE}"
  cp "${ENV_FILE}" "${WORKDIR}/env.default"
  cp "${WORKDIR}/env.existing" "${ENV_FILE}"
  # Append settings introduced by this release, with their default values.
  while IFS= read -r line || [ -n "${line}" ]; do
    key="${line%%=*}"
    case "${key}" in
      '' | \#* | *[!A-Za-z0-9_]*) continue ;;
    esac
    if ! grep -q "^${key}=" "${ENV_FILE}"; then
      printf '%s\n' "${line}" >> "${ENV_FILE}"
    fi
  done < "${WORKDIR}/env.default"
fi

"${PACKAGE_ROOT}/manage.sh" install!

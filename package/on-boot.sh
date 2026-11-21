#!/bin/bash
# Fallback boot hook for devices that run /data/on_boot.d scripts (udm-boot).
# The primary mechanism is amp-runner.service, which manage.sh copies into
# /etc/systemd/system, where it survives reboots and firmware updates.
exec /data/amp-runner/manage.sh on-boot

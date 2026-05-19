#!/bin/sh
ROOT=/app/libexec/bass-studio
export LD_LIBRARY_PATH="${ROOT}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
# Use only the Flatpak ALSA config (PulseAudio default); ignore host /etc/alsa.
unset ALSA_CONFIG_DIRS 2>/dev/null || true
export ALSA_CONFIG_PATH=/app/etc/asound.conf
export ALSA_CARD=pulse
if [ -d "${ROOT}/lib/suil-0" ]; then
  export SUIL_MODULE_DIR="${SUIL_MODULE_DIR:-${ROOT}/lib/suil-0}"
fi
cd "${ROOT}" || exit 1
exec "${ROOT}/bass" "$@"

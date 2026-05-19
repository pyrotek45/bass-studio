#!/bin/sh
ROOT=/app/libexec/bass-studio
export LD_LIBRARY_PATH="${ROOT}/lib${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}"
cd "${ROOT}" || exit 1
exec "${ROOT}/daw-pluginscanner" "$@"

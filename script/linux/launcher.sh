#!/usr/bin/env bash
# Launcher of the standalone Linux build (the Android-Camera file in the app
# folder; also what the AppImage runs): chooses the .env, loads v4l2loopback
# with at least V4L2_SLOTS slots, then starts the GUI.
#
# No "set -e": a failure while loading v4l2loopback must not stop the launcher;
# the GUI starts anyway and shows its own state.
set -uo pipefail
here="$(dirname "$(readlink -f "$0")")"

# The AppImage is read-only: keep a per-user copy of the default .env.
if [[ -n "${APPIMAGE:-}" ]]; then
  cfg="${XDG_CONFIG_HOME:-$HOME/.config}/AndroidCamera/.env"
  if [[ ! -f "${cfg}" ]]; then
    mkdir -p "$(dirname "${cfg}")"
    cp "${here}/.env" "${cfg}"
  fi
else
  cfg="${here}/.env"
fi
export ANDROIDCAMERA_ENV_FILE="${cfg}"

# Reads V4L2_SLOTS from the environment (if present and valid) or from .env
# in the chosen .env file, safely (without sourcing it: .env may contain other
# variables not safe to export to the Python child). Validates integer >= 1.
read_v4l2_slots_from_env() {
  local _val=""
  if [[ -n "${V4L2_SLOTS:-}" && "${V4L2_SLOTS}" =~ ^[1-9][0-9]*$ ]]; then
    return                  # already valid in the environment (exported by the caller)
  fi
  local _env_file=""
  if [[ -f "${ANDROIDCAMERA_ENV_FILE}" ]]; then
    _env_file="${ANDROIDCAMERA_ENV_FILE}"
  fi
  if [[ -n "${_env_file}" ]]; then
    local _line _k
    while IFS= read -r _line || [[ -n "${_line}" ]]; do
      [[ -z "${_line}" || "${_line}" =~ ^[[:space:]]*# ]] && continue
      _k="${_line%%=*}"
      if [[ "${_k}" == "V4L2_SLOTS" ]]; then
        _val="${_line#*=}"
        _val="${_val%%#*}"
        _val="${_val#"${_val%%[![:space:]]*}"}"
        _val="${_val%"${_val##*[![:space:]]}"}"
        case "${_val}" in \'*) _val="${_val#\'}"; _val="${_val%\'}" ;; \"*) _val="${_val#\"}"; _val="${_val%\"}" ;; esac
        break
      fi
    done < "${_env_file}"
    unset _line _k
  fi
  if ! [[ "${_val}" =~ ^[1-9][0-9]*$ ]]; then
    echo "Warning: V4L2_SLOTS='${_val}' is not a valid integer >= 1; using 10." >&2
    V4L2_SLOTS=10
  else
    V4L2_SLOTS="${_val}"
  fi
  export V4L2_SLOTS        # the Python child sees the same N with which we created the slots
}

# Counts how many v4l2loopback devices are currently active (NOT real
# webcams like uvcvideo & similar). No root needed: sysfs reads only.
#
# v4l2loopback devices are *virtual* (/sys/devices/virtual/video4linux):
# they have NO device/driver symlink, so that symlink cannot identify them.
# They expose loopback-only sysfs attributes instead (max_openers, buffers,
# format), which real webcams never have. The driver symlink is still
# accepted in case a build exposes it. Aligned with
# bridge.py::_is_v4l2loopback_node.
loaded_v4l2_count() {
  if [[ ! -d /sys/module/v4l2loopback ]]; then
    echo 0; return
  fi
  local _n=0 _e _drv
  for _e in /sys/class/video4linux/video*; do
    [[ -e "${_e}" ]] || continue
    [[ "${_e##*/}" =~ ^video[0-9]+$ ]] || continue
    if [[ -e "${_e}/max_openers" ]]; then
      _n=$((_n + 1))
      continue
    fi
    _drv="$(readlink -f "${_e}/device/driver" 2>/dev/null || true)"
    if [[ "${_drv##*/}" == "v4l2loopback" ]]; then
      _n=$((_n + 1))
    fi
  done
  echo "${_n}"
}

# Most devices one load of the module can create (0 = unknown, e.g. module
# not loaded): the length of the per-device parameter array video_nr, i.e.
# the compile-time MAX_DEVICES.
module_max_devices() {
  local _f=/sys/module/v4l2loopback/parameters/video_nr _v
  if [[ ! -r "${_f}" ]]; then
    echo 0; return
  fi
  _v="$(cat "${_f}" 2>/dev/null || true)"
  if [[ -z "${_v}" ]]; then
    echo 0; return
  fi
  local -a _arr
  IFS=',' read -r -a _arr <<< "${_v}"
  echo "${#_arr[@]}"
}

# Builds the SUDO[] array used to prefix privileged commands.
#   * already root                → no prefix;
#   * valid sudo ticket (sudo -n) → sudo (no prompt);
#   * stdin is a terminal         → one-time interactive "sudo -v", then sudo;
#   * otherwise (desktop launch)  → pkexec (graphical polkit dialog) for each
#                                   privileged command.
acquire_root_helper() {
  SUDO=()
  if [[ "$(id -u)" -eq 0 ]]; then
    return 0                     # already root
  fi
  if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
    SUDO=(sudo)                  # sudo ticket already valid (no prompt)
    return 0
  fi
  if [[ -t 0 ]] && command -v sudo >/dev/null 2>&1; then
    echo "Root privileges are required to load v4l2loopback…" >&2
    if ! sudo -v; then
      echo "Error: root privileges are required to modprobe v4l2loopback (sudo -v failed)." >&2
      return 1
    fi
    SUDO=(sudo)
    return 0
  fi
  if command -v pkexec >/dev/null 2>&1; then
    SUDO=(pkexec)                # graphical password dialog
    return 0
  fi
  echo "Error: root privileges are required to modprobe v4l2loopback, but neither sudo (with a terminal) nor pkexec is available. Start the program from a terminal." >&2
  return 1
}

# The orchestrator: ensures at least V4L2_SLOTS of our v4l2loopback slots.
# Returns non-zero (with an English message) if it cannot guarantee them;
# the launcher then reports it and starts the GUI anyway. "Our" = device whose driver in /sys/class/video4linux
# is v4l2loopback (see loaded_v4l2_count): real webcams and third-party
# loopback devices do not count.
ensure_v4l2_slots() {
  local want="${V4L2_SLOTS}"
  local have max
  have="$(loaded_v4l2_count)"
  max="$(module_max_devices)"
  if (( max > 0 && want > max )); then
    echo "Note: this v4l2loopback build creates at most ${max} devices; using ${max} slot(s) instead of V4L2_SLOTS=${want}." >&2
    want="${max}"
  fi
  # The GUI child must agree on the (possibly clamped) number of slots.
  export V4L2_SLOTS="${want}"

  if (( have >= want )); then
    echo "v4l2loopback already loaded with ${have} slot(s) (>= ${want}): nothing to do."
    return                          # HAPPY PATH: no sudo prompt
  fi

  acquire_root_helper || return 1  # root needed only in branches that modprobe

  if (( have == 0 )); then          # loading from scratch
    echo "Loading v4l2loopback: devices=${want} exclusive_caps=0 max_buffers=8"
    if ! "${SUDO[@]}" modprobe v4l2loopback \
        devices="${want}" \
        exclusive_caps=0 \
        max_buffers=8; then
      cat >&2 <<'MSG'
Error: modprobe v4l2loopback failed (see the “Loading v4l2loopback: …” line above
for the exact parameters). Make sure v4l2loopback-dkms is installed (see the
README) and compiled for the running kernel.
MSG
      return 1
    fi
    sleep 0.3
    check_loaded_slots "${want}"
    return
  fi

  # have > 0 and != want → reload
  echo "v4l2loopback loaded with ${have} slot(s); need ${want} — unloading and reloading…" >&2
  if ! "${SUDO[@]}" modprobe -r v4l2loopback; then
    cat >&2 <<'MSG'
Error: cannot unload v4l2loopback to recreate the slots.
A consumer (typically OBS, VLC, or a browser) holds /dev/videoN open, so the
kernel refuses to remove the module. Close OBS/VLC and any other program using
the webcam, then relaunch the application.
MSG
    return 1
  fi
  sleep 0.2
  echo "Reloading v4l2loopback: devices=${want} exclusive_caps=0 max_buffers=8"
  if ! "${SUDO[@]}" modprobe v4l2loopback \
      devices="${want}" \
      exclusive_caps=0 \
      max_buffers=8; then
    cat >&2 <<'MSG'
Error: modprobe v4l2loopback failed after unloading (see the “Reloading
v4l2loopback: …” line above for the exact parameters). Make sure
v4l2loopback-dkms is installed and compatible with the running kernel
(see the README).
MSG
    return 1
  fi
  sleep 0.3
  check_loaded_slots "${want}"
}

# After a (re)load: verify the slot count. Fewer slots than requested only
# because of the module limit (detectable once the module is loaded) is a
# warning: the GUI runs with the slots that exist.
check_loaded_slots() {
  local want="$1" after max
  after="$(loaded_v4l2_count)"
  max="$(module_max_devices)"
  if (( after < want )); then
    if (( max > 0 && after >= max )); then
      echo "Note: v4l2loopback created ${after} slot(s), its maximum; V4L2_SLOTS=${want} reduced to ${after}." >&2
      export V4L2_SLOTS="${after}"
    else
      echo "Error: loaded only ${after} slot(s) of ${want} requested." >&2
      return 1
    fi
  fi
  echo "v4l2loopback loaded with ${after} slot(s)."
}

# A failure is reported but never stops the GUI.
errlog="$(mktemp -t androidcamera-launch.XXXXXX)"
read_v4l2_slots_from_env
if ! ensure_v4l2_slots 2>"${errlog}"; then
  cat "${errlog}" >&2
  if [[ ! -t 0 ]] && command -v notify-send >/dev/null 2>&1; then
    notify-send -u critical "AndroidCamera" "$(cat "${errlog}")" || true
  fi
else
  cat "${errlog}" >&2
fi
rm -f "${errlog}"

exec "${here}/android-camera-gui" "$@"

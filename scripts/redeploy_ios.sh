#!/usr/bin/env bash
# Build Archie for generic iOS and install it on a connected iPhone.
#
# Avoids Xcode "prepare for development" / Developer Disk Image (DDI) coupling:
#   - build uses generic/platform=iOS (no live device destination)
#   - install uses ideviceinstaller → installation_proxy (works when DDI cannot mount)
#
# Usage: ./scripts/redeploy_ios.sh
# Env:
#   ARCHIE_DEVELOPMENT_TEAM  Apple team id (default: 3RA377US5A)
#   ARCHIE_DEVICE            Device UDID (default: first USB iPhone from idevice_id / xctrace)
#   ARCHIE_DERIVED_DATA      DerivedData path (default: /tmp/archie-dd)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ARCHIE_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
PROJECT="${ARCHIE_ROOT}/Apps/Archie.xcodeproj"
SCHEME="Archie"
TEAM="${ARCHIE_DEVELOPMENT_TEAM:-3RA377US5A}"
DERIVED="${ARCHIE_DERIVED_DATA:-/tmp/archie-dd}"
BUNDLE_ID="com.manuscanis.archie"
BUILD_LOG="${DERIVED}/archie-build.log"
IPA_DIR="${DERIVED}/archie-ipa"

die() {
  echo "error: $*" >&2
  exit 1
}

require() {
  command -v "$1" >/dev/null 2>&1 || die "missing $1 — install it (e.g. brew install $1)"
}

require xcodebuild
require ideviceinstaller
require idevice_id
require zip

# ArchieCore .swift files are compiled into the Archie app target (same module).
# Accidental `import ArchieCore` (valid for SPM Mac targets) breaks the iOS build.
strip_archie_core_imports() {
  local app_dir="${ARCHIE_ROOT}/Apps/Archie"
  local f changed=0
  shopt -s nullglob
  for f in "${app_dir}"/*.swift; do
    if grep -q '^import ArchieCore$' "${f}"; then
      echo "fix: stripping import ArchieCore from Apps/Archie/$(basename "${f}")"
      # macOS/BSD sed: in-place, no backup
      sed -i '' '/^import ArchieCore$/d' "${f}"
      changed=1
    fi
  done
  shopt -u nullglob
  if [[ "${changed}" -eq 1 ]]; then
    echo "fix: ArchieCore is inlined in the app target — do not import it from Apps/Archie"
  fi
}

pick_device() {
  if [[ -n "${ARCHIE_DEVICE:-}" ]]; then
    echo "${ARCHIE_DEVICE}"
    return
  fi

  # Prefer usbmux (no DDI / Xcode device prep).
  local udid
  udid="$(idevice_id -l 2>/dev/null | head -1 || true)"
  if [[ -n "${udid}" ]]; then
    echo "${udid}"
    return
  fi

  # Fallback: xctrace (may list network devices too).
  # Physical iPhone lines look like: Name (17.5.1) (00008030-…)
  local line
  line="$(
    xcrun xctrace list devices 2>/dev/null \
      | awk '
          /^== Devices ==$/ { in_dev=1; next }
          /^== Simulators ==$/ { in_dev=0 }
          in_dev && /\([0-9]+\.[0-9][^)]*\) \([0-9A-Fa-f-]{20,}\)/ {
            print
            exit
          }
        '
  )"
  [[ -n "${line}" ]] || die "no connected iPhone — plug in and trust this Mac"

  udid="$(echo "${line}" | sed -n 's/.*(\([0-9A-Fa-f-]\{20,\}\))$/\1/p')"
  [[ -n "${udid}" ]] || die "could not parse device UDID from: ${line}"
  echo "${udid}"
}

device_name_for() {
  local id="$1"
  local name=""
  if command -v ideviceinfo >/dev/null 2>&1; then
    name="$(ideviceinfo -u "${id}" -k DeviceName 2>/dev/null || true)"
  fi
  if [[ -z "${name}" ]]; then
    name="$(
      xcrun xctrace list devices 2>/dev/null \
        | awk -v id="${id}" '
            index($0, "(" id ")") {
              sub(/ \([0-9]+\.[0-9][^)]*\) \([^)]+\)$/, "")
              print
              exit
            }
          '
    )"
  fi
  echo "${name}"
}

package_ipa() {
  local app="$1"
  local ipa="$2"
  local stage
  stage="$(dirname "${ipa}")/payload-stage"
  rm -rf "${stage}"
  mkdir -p "${stage}/Payload"
  cp -R "${app}" "${stage}/Payload/"
  rm -f "${ipa}"
  (cd "${stage}" && zip -qry "${ipa}" Payload)
  rm -rf "${stage}"
}

install_via_installation_proxy() {
  local udid="$1"
  local ipa="$2"
  # Talks to installation_proxy over lockdown — does not mount a Developer Disk Image.
  ideviceinstaller -u "${udid}" -i "${ipa}"
}

try_launch() {
  local udid="$1"
  # Launch needs DDI / debugserver on many OS+Xcode pairs; never fail redeploy for it.
  if xcrun devicectl device process launch --device "${udid}" "${BUNDLE_ID}" 2>/dev/null; then
    return 0
  fi
  echo "note: could not auto-launch (DDI/debug not available for this iOS+Xcode pair) — open Archie on the phone" >&2
  return 0
}

DEVICE_ID="$(pick_device)"
DEVICE_NAME="$(device_name_for "${DEVICE_ID}")"
DEVICE_NAME="${DEVICE_NAME:-${DEVICE_ID}}"

echo "device: ${DEVICE_NAME} (${DEVICE_ID})"
echo "team:   ${TEAM}"

strip_archie_core_imports

echo "building… (generic iOS; log: ${BUILD_LOG})"

mkdir -p "${DERIVED}"
# generic/platform=iOS: compile+sign without waiting for the phone to be "prepared".
if ! xcodebuild \
  -project "${PROJECT}" \
  -scheme "${SCHEME}" \
  -destination 'generic/platform=iOS' \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  DEVELOPMENT_TEAM="${TEAM}" \
  -derivedDataPath "${DERIVED}" \
  -quiet \
  build >"${BUILD_LOG}" 2>&1
then
  echo "error: xcodebuild failed — last 80 lines of ${BUILD_LOG}:" >&2
  tail -n 80 "${BUILD_LOG}" >&2 || true
  exit 1
fi

APP="${DERIVED}/Build/Products/Debug-iphoneos/Archie.app"
if [[ ! -d "${APP}" ]]; then
  APP="$(
    find "${DERIVED}/Build/Products" -path '*iphoneos*/Archie.app' -type d 2>/dev/null \
      | head -1
  )"
fi
[[ -n "${APP}" && -d "${APP}" ]] || die "Archie.app not found under ${DERIVED}/Build/Products (see ${BUILD_LOG})"

mkdir -p "${IPA_DIR}"
IPA="${IPA_DIR}/Archie.ipa"
echo "packaging ${IPA}…"
package_ipa "${APP}" "${IPA}"

echo "installing via installation_proxy (no DDI)…"
if ! install_via_installation_proxy "${DEVICE_ID}" "${IPA}"; then
  die "install failed — unlock once and Trust This Computer if prompted, then retry"
fi

try_launch "${DEVICE_ID}"

echo "redeployed ✓  open Archie on the phone if it did not launch; unlock for Photos/network prompts"

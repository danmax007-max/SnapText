#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="SnapText"
APP_BUNDLE="${ROOT_DIR}/${APP_NAME}.app"
APPLICATIONS_BUNDLE="/Applications/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

INFO_PLIST_SOURCE="${ROOT_DIR}/Resources/Info.plist"
ENTITLEMENTS_SOURCE="${ROOT_DIR}/Resources/SnapText.entitlements"
ICON_SOURCE="${ROOT_DIR}/Resources/AppIcon.icns"

LOCAL_CERT_NAME="SnapText Local Dev"
LOGIN_KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

INSTALL_TO_APPLICATIONS="${INSTALL_TO_APPLICATIONS:-0}"
for arg in "$@"; do
    case "${arg}" in
        --install)
            INSTALL_TO_APPLICATIONS=1
            ;;
        *)
            echo "error: Unknown argument '${arg}'. Usage: $0 [--install]" >&2
            exit 1
            ;;
    esac
done

TMP_CERT_DIR=""
cleanup() {
    if [[ -n "${TMP_CERT_DIR}" && -d "${TMP_CERT_DIR}" ]]; then
        rm -rf "${TMP_CERT_DIR}"
    fi
}
trap cleanup EXIT

USE_TIMESTAMP=1
SIGN_KEYCHAIN=""

resolve_signing_identity() {
    if [[ -n "${SIGN_IDENTITY:-}" ]]; then
        if [[ "${SIGN_IDENTITY}" == "-" || "${SIGN_IDENTITY}" == "${LOCAL_CERT_NAME}" ]]; then
            USE_TIMESTAMP=0
        fi
        echo "Using requested signing identity: ${SIGN_IDENTITY}"
        return 0
    fi

    local dev_identity
    dev_identity="$(
        security find-identity -v -p codesigning 2>/dev/null \
            | grep -E 'Apple Development:|Developer ID Application:' \
            | head -n 1 \
            | awk '{print $2}' || true
    )"

    if [[ -n "${dev_identity}" ]]; then
        SIGN_IDENTITY="${dev_identity}"
        USE_TIMESTAMP=1
        echo "Using Apple Developer signing identity: ${SIGN_IDENTITY}"
        return 0
    fi

    if [[ ! -f "${LOGIN_KEYCHAIN}" || ! -w "${LOGIN_KEYCHAIN}" ]]; then
        if [[ "${ALLOW_ADHOC_FALLBACK:-0}" == "1" ]]; then
            echo "warning: Login keychain (${LOGIN_KEYCHAIN}) is not accessible; falling back to ad-hoc signing because ALLOW_ADHOC_FALLBACK=1." >&2
            SIGN_IDENTITY="-"
            USE_TIMESTAMP=0
            return 0
        fi
        echo "error: Login keychain (${LOGIN_KEYCHAIN}) is not accessible or writable to create/use '${LOCAL_CERT_NAME}'." >&2
        echo "Run this script from your regular shell session (or set ALLOW_ADHOC_FALLBACK=1 to test an ad-hoc build)." >&2
        return 1
    fi

    if security find-identity -p codesigning "${LOGIN_KEYCHAIN}" 2>/dev/null | grep -F "\"${LOCAL_CERT_NAME}\"" >/dev/null; then
        echo "Reusing existing persistent certificate '${LOCAL_CERT_NAME}' in ${LOGIN_KEYCHAIN}"
    else
        echo "Creating persistent local code-signing certificate '${LOCAL_CERT_NAME}' in ${LOGIN_KEYCHAIN}..."
        TMP_CERT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/snaptext-cert.XXXXXX")"
        local cfg_file="${TMP_CERT_DIR}/openssl.cnf"
        local key_file="${TMP_CERT_DIR}/key.pem"
        local cert_file="${TMP_CERT_DIR}/cert.pem"
        local tmp_p12="${TMP_CERT_DIR}/cert.p12"
        local p12_pass="$(/usr/bin/openssl rand -hex 16)"

        cat > "${cfg_file}" <<'CNF'
[ req ]
default_bits = 2048
distinguished_name = req_distinguished_name
x509_extensions = v3_codesign
prompt = no

[ req_distinguished_name ]
CN = SnapText Local Dev

[ v3_codesign ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF

        /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes \
            -keyout "${key_file}" \
            -out "${cert_file}" \
            -days 3650 \
            -config "${cfg_file}" >/dev/null 2>&1

        /usr/bin/openssl pkcs12 -export \
            -inkey "${key_file}" \
            -in "${cert_file}" \
            -out "${tmp_p12}" \
            -passout "pass:${p12_pass}" \
            -name "${LOCAL_CERT_NAME}" >/dev/null 2>&1

        security import "${tmp_p12}" \
            -k "${LOGIN_KEYCHAIN}" \
            -P "${p12_pass}" \
            -T /usr/bin/codesign \
            -T /usr/bin/security >/dev/null
    fi

    SIGN_IDENTITY="${LOCAL_CERT_NAME}"
    SIGN_KEYCHAIN="${LOGIN_KEYCHAIN}"
    USE_TIMESTAMP=0
}

cd "${ROOT_DIR}"

export TMPDIR="/tmp"
export CLANG_MODULE_CACHE_PATH="/tmp/swift-module-cache"

if [[ ! -f "${ICON_SOURCE}" ]]; then
    echo "Generating AppIcon.icns..."
    swift "${ROOT_DIR}/scripts/generate_icon.swift" "${ICON_SOURCE}"
fi

echo "Building ${APP_NAME} (release, arm64)..."
swift build -c release --arch arm64 --disable-sandbox --cache-path /tmp/swiftpm-cache

BIN_DIR="$(swift build -c release --arch arm64 --disable-sandbox --cache-path /tmp/swiftpm-cache --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"

if [[ ! -x "${BIN_PATH}" ]]; then
    echo "error: Built binary not found at ${BIN_PATH}" >&2
    exit 1
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp "${ICON_SOURCE}" "${RESOURCES_DIR}/AppIcon.icns"
cp "${INFO_PLIST_SOURCE}" "${CONTENTS_DIR}/Info.plist"

plutil -lint "${CONTENTS_DIR}/Info.plist" >/dev/null

resolve_signing_identity

xattr -cr "${APP_BUNDLE}"

CODESIGN_ARGS=(
    --force
    --deep
    --options runtime
    --entitlements "${ENTITLEMENTS_SOURCE}"
    --sign "${SIGN_IDENTITY}"
)

if [[ -n "${SIGN_KEYCHAIN}" ]]; then
    CODESIGN_ARGS+=(--keychain "${SIGN_KEYCHAIN}")
fi

if [[ "${USE_TIMESTAMP}" == "0" ]]; then
    CODESIGN_ARGS+=(--timestamp=none)
fi

codesign "${CODESIGN_ARGS[@]}" "${APP_BUNDLE}"
xattr -cr "${APP_BUNDLE}"
codesign --verify --deep --strict --verbose=2 "${APP_BUNDLE}"
echo "Designated Requirement:"
codesign -d -r - "${APP_BUNDLE}" 2>&1 || true
touch "${APP_BUNDLE}"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "${LSREGISTER}" ]]; then
    "${LSREGISTER}" -f "${APP_BUNDLE}" >/dev/null 2>&1 || true
fi

echo "Created and signed ${APP_BUNDLE}"

if [[ "${INSTALL_TO_APPLICATIONS}" == "1" ]]; then
    echo "Installing ${APP_NAME}.app to ${APPLICATIONS_BUNDLE}..."
    rm -rf "${APPLICATIONS_BUNDLE}"
    ditto "${APP_BUNDLE}" "${APPLICATIONS_BUNDLE}"
    if [[ -x "${LSREGISTER}" ]]; then
        "${LSREGISTER}" -f "${APPLICATIONS_BUNDLE}" >/dev/null 2>&1 || true
    fi
    echo "Installed ${APPLICATIONS_BUNDLE}"
    echo "WARNING: A second copy remains at ${APP_BUNDLE}. Launch only ${APPLICATIONS_BUNDLE} (or delete ${APP_BUNDLE}) so macOS TCC does not confuse bundle paths."
elif [[ -d "${APPLICATIONS_BUNDLE}" ]]; then
    echo "WARNING: Duplicate ${APP_NAME}.app detected at ${APPLICATIONS_BUNDLE} alongside ${APP_BUNDLE}."
    echo "         Running both copies can confuse macOS Screen Recording permissions."
    echo "         Run '$0 --install' to update ${APPLICATIONS_BUNDLE}, or remove one copy."
else
    echo "Tip: Run '$0 --install' to copy the signed bundle cleanly into ${APPLICATIONS_BUNDLE}."
fi

# The secret environment variables of the Mac workflow. Sourced; no value is ever printed.
archive_secrets="LIME_INSTALLER_P12_BASE64 LIME_INSTALLER_P12_PASSWORD LIME_NOTARY_KEY_BASE64 LIME_NOTARY_KEY_ID LIME_NOTARY_ISSUER_ID LIME_RELEASE_TOKEN"

require_secrets() {
    missing=''
    for name in "$@"; do
        [ -n "$(printenv "$name" || true)" ] || missing="$missing $name"
    done
    if [ -n "$missing" ]; then
        echo "error: missing secret environment variables in the Xcode Cloud workflow:$missing" >&2
        exit 1
    fi
}

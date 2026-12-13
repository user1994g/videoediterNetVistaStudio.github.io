#!/bin/sh
# Read-only build check. Never signs code, edits Keychain, or resets permissions.
set -eu

signing_check_usage() {
    printf '%s\n' 'Usage: sh Tests/check_macos_signing.sh [--release] "NetVista Studio.app"' \
        'Default: verify the local bundle and warn about ad-hoc permission identity.' \
        '--release: additionally require Apple Developer ID, hardened runtime,' \
        '           a secure timestamp and an update-stable designated requirement.' \
        'This checks signing only; it does not claim notarization or grant access.'
}
signing_check_fail() { printf 'Mac signing check failed: %s\n' "$*" >&2; exit 1; }

SIGNING_CHECK_MODE=local
case "${1:-}" in
    --help|-h) signing_check_usage; exit 0 ;;
    --release) SIGNING_CHECK_MODE=release; shift ;;
esac
[ "$#" -eq 1 ] || { signing_check_usage >&2; exit 2; }
SIGNING_CHECK_APP=$1
case "$SIGNING_CHECK_APP" in *.app) ;; *) signing_check_fail 'Expected an .app bundle.' ;; esac
[ -d "$SIGNING_CHECK_APP" ] || signing_check_fail 'App bundle does not exist.'
[ -x /usr/bin/codesign ] && [ -x /usr/libexec/PlistBuddy ] || signing_check_fail 'Run this check on macOS.'

SIGNING_CHECK_EXPECTED_ID=local.netvista.studio
SIGNING_CHECK_BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$SIGNING_CHECK_APP/Contents/Info.plist") || signing_check_fail 'Missing bundle identifier.'
[ "$SIGNING_CHECK_BUNDLE_ID" = "$SIGNING_CHECK_EXPECTED_ID" ] || signing_check_fail 'Unexpected bundle identifier.'
/usr/bin/codesign --verify --deep --strict "$SIGNING_CHECK_APP" || signing_check_fail 'Bundle signature is invalid.'
SIGNING_CHECK_INFO=$(/usr/bin/codesign -d --verbose=4 "$SIGNING_CHECK_APP" 2>&1) || signing_check_fail 'Cannot inspect the code signature.'
SIGNING_CHECK_CODE_ID=$(printf '%s\n' "$SIGNING_CHECK_INFO" | sed -n 's/^Identifier=//p')
[ "$SIGNING_CHECK_CODE_ID" = "$SIGNING_CHECK_EXPECTED_ID" ] || signing_check_fail 'Code-signing identifier differs from the bundle identifier.'

if printf '%s\n' "$SIGNING_CHECK_INFO" | grep -Fx 'Signature=adhoc' >/dev/null; then
    [ "$SIGNING_CHECK_MODE" != release ] || signing_check_fail 'A public release cannot use an ad-hoc signature.'
    printf '%s\n' 'Verified local ad-hoc NetVista Studio bundle.' \
        'WARNING: its identity may change on rebuild. macOS can require Accessibility approval again.' \
        'For public updates, use the same Apple Developer ID identity and notarize the release.'
    exit 0
fi

if [ "$SIGNING_CHECK_MODE" = local ]; then
    printf '%s\n' 'Verified signed local NetVista Studio bundle. Use --release to check Developer ID release requirements.'
    exit 0
fi

printf '%s\n' "$SIGNING_CHECK_INFO" | grep '^Authority=Developer ID Application:' >/dev/null || signing_check_fail 'Release needs a Developer ID Application certificate.'
SIGNING_CHECK_TEAM=$(printf '%s\n' "$SIGNING_CHECK_INFO" | sed -n 's/^TeamIdentifier=//p')
printf '%s\n' "$SIGNING_CHECK_TEAM" | grep -Eq '^[A-Z0-9]{10}$' || signing_check_fail 'Release has no valid TeamIdentifier.'
printf '%s\n' "$SIGNING_CHECK_INFO" | grep -Eq '^CodeDirectory .*flags=[^ ]*\(([^)]*,)?runtime(,[^)]*)?\)' || signing_check_fail 'Hardened runtime is not enabled.'
SIGNING_CHECK_TIMESTAMP=$(printf '%s\n' "$SIGNING_CHECK_INFO" | sed -n 's/^Timestamp=//p')
case "$SIGNING_CHECK_TIMESTAMP" in ''|none|None|not\ set) signing_check_fail 'Release needs a secure signing timestamp.' ;; esac

# Certificate display names are not proof of origin. Validate Apple's anchor
# and Developer ID Application certificate-policy OIDs, as well as ID and team.
SIGNING_CHECK_REQUIREMENT="anchor apple generic and identifier \"$SIGNING_CHECK_EXPECTED_ID\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$SIGNING_CHECK_TEAM\""
/usr/bin/codesign --verify --strict -R="$SIGNING_CHECK_REQUIREMENT" "$SIGNING_CHECK_APP" || signing_check_fail 'Certificate chain is not the expected Apple Developer ID Application identity.'

SIGNING_CHECK_DR_OUTPUT=$(/usr/bin/codesign -d -r- "$SIGNING_CHECK_APP" 2>&1) || signing_check_fail 'Cannot inspect the designated requirement.'
SIGNING_CHECK_DR=$(printf '%s\n' "$SIGNING_CHECK_DR_OUTPUT" | sed -n 's/^designated => //p; s/^# designated => //p')
[ -n "$SIGNING_CHECK_DR" ] || signing_check_fail 'Missing designated requirement.'
# This gate accepts the normal conjunctive Developer ID requirement. Broader
# alternatives or hash-pinned identities need human review, not automatic trust.
if printf '%s\n' "$SIGNING_CHECK_DR" | grep -Eq '(^|[[:space:]])(or|not|always|never|cdhash)([[:space:]]|$)|[!|]'; then
    signing_check_fail 'Nonstandard or hash-pinned designated requirement needs manual review.'
fi
printf '%s\n' "$SIGNING_CHECK_DR" | grep -F "identifier \"$SIGNING_CHECK_EXPECTED_ID\"" >/dev/null || signing_check_fail 'Designated requirement does not pin NetVista identifier.'
printf '%s\n' "$SIGNING_CHECK_DR" | grep -F 'anchor apple generic' >/dev/null || signing_check_fail 'Designated requirement does not pin Apple certificate origin.'
printf '%s\n' "$SIGNING_CHECK_DR" | grep -Eq "certificate leaf\[subject\.OU\] = \"?$SIGNING_CHECK_TEAM\"?([[:space:]]|$)" || signing_check_fail 'Designated requirement does not pin the signing team.'
printf '%s\n' "$SIGNING_CHECK_DR" | grep -F 'certificate leaf[field.1.2.840.113635.100.6.1.13]' >/dev/null || signing_check_fail 'Designated requirement does not pin Developer ID Application policy.'

printf '%s\n' 'Verified Developer ID signature, Apple certificate origin, hardened runtime, secure timestamp and update-stable identity.' \
    'Notarization and a real Gatekeeper-enabled Mac launch still require separate verification.'

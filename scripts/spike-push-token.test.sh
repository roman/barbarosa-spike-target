#!/usr/bin/env bash
#
# Covers everything that happens before the first API call. No case reaches
# GitHub: a suite that minted real tokens would need an app, an installation
# and a network, and would leave live credentials in a test log.
#
# The signature is verified rather than merely produced. A JWT that is
# well-formed but wrongly signed fails at GitHub as a 401, which reads exactly
# like a wrong app id.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MINT=(bash "$SCRIPT_DIR/spike-push-token.sh")

pass_count=0
fail_count=0
declare -a failures=()

_pass() {
  printf 'PASS: %s\n' "$1"
  pass_count=$((pass_count + 1))
}

_fail() {
  printf 'FAIL: %s\n  expected: %s\n  got:      %s\n' "$1" "$2" "$3" >&2
  fail_count=$((fail_count + 1))
  failures+=("$1")
}

assert_eq() {
  local name="$1" expected="$2" got="$3"
  if [[ "$expected" == "$got" ]]; then _pass "$name"; else _fail "$name" "$expected" "$got"; fi
}

assert_nonzero_exit() {
  local name="$1" rc="$2"
  if [[ "$rc" -ne 0 ]]; then _pass "$name"; else _fail "$name" "non-zero exit" "exit 0"; fi
}

command -v openssl >/dev/null ||
  { echo "spike-push-token.test: openssl not on PATH; run inside the devenv shell" >&2; exit 2; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# A throwaway keypair, in the same PKCS#1 shape GitHub hands out. Errors are not
# silenced: a failure here produces no cases rather than a wrong one.
openssl genrsa -traditional -out "$WORK/app.pem" 2048
openssl rsa -in "$WORK/app.pem" -pubout -out "$WORK/app.pub"

# Base64url back to base64, so openssl can read what the script wrote. The
# padding is grown a character at a time rather than computed and printf'd:
# `printf '=%.0s' $(seq 1 0)` emits one '=' rather than none, because printf
# applies its format once even with no arguments.
b64url_decode() {
  local data="$1"
  while (( ${#data} % 4 )); do data+="="; done
  printf '%s' "$data" | tr '\-_' '+/' | openssl base64 -d -A
}

# --- The JWT is well formed -------------------------------------------------

jwt="$("${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" --jwt-only)"

IFS='.' read -r header_b64 payload_b64 signature_b64 <<<"$jwt"

header="$(b64url_decode "$header_b64")"
assert_eq "it is signed with RS256" "RS256" "$(jq -r .alg <<<"$header")"
assert_eq "it declares itself a jwt" "JWT" "$(jq -r .typ <<<"$header")"

payload="$(b64url_decode "$payload_b64")"
assert_eq "the issuer is the app id" "12345" "$(jq -r .iss <<<"$payload")"

# GitHub's rule is about the future, not the span: exp may be at most ten
# minutes from now. Asserting exp - iat instead would pass for a JWT backdated
# an hour and already expired.
assert_eq "it expires inside GitHub's ten-minute ceiling" "true" \
  "$(jq -r --argjson now "$(date +%s)" '(.exp - $now) > 0 and (.exp - $now) <= 600' <<<"$payload")"

# Backdated against clock skew: GitHub rejects a JWT whose iat is in its future.
assert_eq "it is backdated a minute" "true" \
  "$(jq -r --argjson now "$(date +%s)" '.iat <= ($now - 59)' <<<"$payload")"

assert_eq "no base64 padding survives" "0" "$(grep -c '=' <<<"$jwt" || true)"

# --- The signature is real --------------------------------------------------

b64url_decode "$signature_b64" >"$WORK/sig.bin"
printf '%s' "$header_b64.$payload_b64" >"$WORK/signed.txt"

if openssl dgst -sha256 -verify "$WORK/app.pub" -signature "$WORK/sig.bin" "$WORK/signed.txt" >/dev/null 2>&1; then
  _pass "the signature verifies against the app's public key"
else
  _fail "the signature verifies against the app's public key" "verified" "rejected"
fi

# The same check, against a key that did not sign it, so the case above is
# testing the signature rather than openssl's willingness to say OK.
openssl genrsa -traditional -out "$WORK/other.pem" 2048 2>/dev/null
openssl rsa -in "$WORK/other.pem" -pubout -out "$WORK/other.pub" 2>/dev/null
if openssl dgst -sha256 -verify "$WORK/other.pub" -signature "$WORK/sig.bin" "$WORK/signed.txt" >/dev/null 2>&1; then
  _fail "a different key does not verify it" "rejected" "verified"
else
  _pass "a different key does not verify it"
fi

# --- Refusals ---------------------------------------------------------------

rc=0
"${MINT[@]}" --private-key "$WORK/app.pem" --repo o/n 2>/dev/null || rc=$?
assert_nonzero_exit "--app-id is required" "$rc"

rc=0
"${MINT[@]}" --app-id 12345 --repo o/n 2>/dev/null || rc=$?
assert_nonzero_exit "--private-key is required" "$rc"

rc=0
"${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" 2>/dev/null || rc=$?
assert_nonzero_exit "--repo is required unless only the jwt is wanted" "$rc"

rc=0
"${MINT[@]}" --app-id not-a-number --private-key "$WORK/app.pem" --jwt-only 2>/dev/null || rc=$?
assert_nonzero_exit "a non-numeric app id is refused" "$rc"

rc=0
"${MINT[@]}" --app-id 12345 --private-key "$WORK/no-such.pem" --jwt-only 2>/dev/null || rc=$?
assert_nonzero_exit "a missing private key is refused" "$rc"

rc=0
"${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" --repo justaname 2>/dev/null || rc=$?
assert_nonzero_exit "a repo without an owner is refused" "$rc"

rc=0
"${MINT[@]}" --app-id 12345 --private-key 2>/dev/null || rc=$?
assert_nonzero_exit "a flag with no value is refused" "$rc"

# The key has to be the app's, and a wrong file must fail here rather than as a
# 401 an hour of debugging later.
printf 'not a key\n' >"$WORK/junk.pem"
rc=0
"${MINT[@]}" --app-id 12345 --private-key "$WORK/junk.pem" --jwt-only 2>/dev/null || rc=$?
assert_nonzero_exit "a file that is not a key is refused" "$rc"

# --- Nothing but the jwt on stdout ------------------------------------------
#
# The token is piped into a worker, so anything chatty on stdout would be read
# as part of the credential.

stdout_lines="$("${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" --jwt-only 2>/dev/null | wc -l)"
assert_eq "stdout carries one line and no commentary" "1" "$stdout_lines"

# --- What the credential does on the wire -----------------------------------
#
# A8 is the claim that the credential stays off argv. Everything above tests the
# JWT builder; none of it looks at how the JWT reaches curl. A stub on PATH
# records both, so the property can be asserted rather than argued from the
# shape of the code.

STUB_BIN="$WORK/bin"
mkdir -p "$STUB_BIN"
cat >"$STUB_BIN/curl" <<'STUB'
#!/usr/bin/env bash
# Records how it was called, then answers whatever the case asked for. The two
# calls answer separately: GitHub returns 200 for the installation lookup and
# 201 for the mint, so one status for both would let a script that ignores the
# difference pass.
printf '%s\n' "$*" >>"$CURL_ARGV_LOG"
cat >>"$CURL_STDIN_LOG"
if [[ "$*" == *"--request POST"* ]]; then
  printf '%s\n%s' "${CURL_POST_BODY:-${CURL_BODY:-{\}}}" "${CURL_POST_STATUS:-201}"
else
  printf '%s\n%s' "${CURL_BODY:-{\}}" "${CURL_STATUS:-200}"
fi
STUB
chmod +x "$STUB_BIN/curl"

# Cases vary the stub's answers through CURL_* rather than through arguments,
# so this takes none.
mint_with_stub() {
  CURL_ARGV_LOG="$WORK/argv.log" CURL_STDIN_LOG="$WORK/stdin.log" \
    PATH="$STUB_BIN:$PATH" \
    "${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" --repo owner/name
}

: >"$WORK/argv.log"
: >"$WORK/stdin.log"
CURL_BODY='{"id":42,"token":"ghs_stub"}' CURL_STATUS=200 mint_with_stub >"$WORK/out.txt" 2>/dev/null || true

argv="$(cat "$WORK/argv.log")"
stdin="$(cat "$WORK/stdin.log")"

if [[ $argv == *"Bearer"* || $argv == *"eyJ"* ]]; then
  _fail "the app jwt never reaches curl's arguments" "no credential in argv" "$argv"
else
  _pass "the app jwt never reaches curl's arguments"
fi

if [[ $stdin == *"Authorization: Bearer eyJ"* ]]; then
  _pass "the app jwt reaches curl on stdin instead"
else
  _fail "the app jwt reaches curl on stdin instead" "*Authorization: Bearer eyJ*" "$stdin"
fi

assert_eq "it asks for the installation of the named repository" "true" \
  "$([[ $argv == *"/repos/owner/name/installation"* ]] && echo true || echo false)"
assert_eq "it mints against the installation the lookup returned" "true" \
  "$([[ $argv == *"/app/installations/42/access_tokens"* ]] && echo true || echo false)"

# GitHub's API takes bare repository names here, not owner/name. Sending the
# full name is accepted and silently scopes the token to nothing.
assert_eq "the token is scoped by bare repository name" "true" \
  "$([[ $argv == *'"repositories":["name"]'* ]] && echo true || echo false)"
assert_eq "and carries the default permission" "true" \
  "$([[ $argv == *'"contents":"write"'* ]] && echo true || echo false)"

assert_eq "the minted token is what lands on stdout" "ghs_stub" "$(cat "$WORK/out.txt")"

# The mint answers 201, not 200. A script that accepted any 2xx would pass this
# without ever having read GitHub's contract.
: >"$WORK/argv.log"; : >"$WORK/stdin.log"
rc=0
out="$(CURL_BODY='{"id":42}' CURL_POST_BODY='{"token":"ghs_stub"}' CURL_POST_STATUS=200 \
  mint_with_stub 2>/dev/null)" || rc=$?
assert_nonzero_exit "a mint answering 200 rather than 201 is not trusted" "$rc"
assert_eq "and prints nothing" "" "$out"

# --- Failures on the wire ---------------------------------------------------

: >"$WORK/argv.log"; : >"$WORK/stdin.log"
rc=0
out="$(CURL_BODY='{"message":"Bad credentials"}' CURL_STATUS=401 mint_with_stub 2>/dev/null)" || rc=$?
assert_nonzero_exit "a rejected jwt fails the run" "$rc"
assert_eq "and prints no token" "" "$out"

: >"$WORK/argv.log"; : >"$WORK/stdin.log"
err="$(CURL_BODY='{"message":"Not Found"}' CURL_STATUS=404 mint_with_stub 2>&1 >/dev/null)" || true
assert_eq "a missing installation says so, rather than blaming the key" "true" \
  "$([[ $err == *"not installed"* ]] && echo true || echo false)"

: >"$WORK/argv.log"; : >"$WORK/stdin.log"
err="$(CURL_BODY='{"message":"Bad credentials"}' CURL_STATUS=401 mint_with_stub 2>&1 >/dev/null)" || true
assert_eq "a rejected key blames the key, rather than the installation" "true" \
  "$([[ $err == *"$WORK/app.pem"* ]] && echo true || echo false)"

: >"$WORK/argv.log"; : >"$WORK/stdin.log"
rc=0
out="$(CURL_BODY='<html>maintenance</html>' CURL_STATUS=200 mint_with_stub 2>/dev/null)" || rc=$?
assert_nonzero_exit "a response that is not JSON fails the run" "$rc"
assert_eq "and still prints no token" "" "$out"

# --- Bad arguments cost no API call -----------------------------------------

: >"$WORK/argv.log"
rc=0
CURL_ARGV_LOG="$WORK/argv.log" CURL_STDIN_LOG="$WORK/stdin.log" PATH="$STUB_BIN:$PATH" \
  "${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" --repo owner/name \
  --permissions 'contents=write' 2>/dev/null || rc=$?
assert_nonzero_exit "malformed --permissions is refused" "$rc"
assert_eq "and is refused before any request is made" "0" "$(wc -l <"$WORK/argv.log")"

rc=0
"${MINT[@]}" --app-id 12345 --private-key "$WORK/app.pem" --repo owner/name/extra 2>/dev/null || rc=$?
assert_nonzero_exit "a three-part repo is refused" "$rc"

# --- Summary ----------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass_count" "$fail_count"
if [[ $fail_count -gt 0 ]]; then
  printf 'failed: %s\n' "${failures[@]}" >&2
  exit 1
fi

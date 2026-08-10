#!/usr/bin/env bash
#
# spike-push-token — mint a short-lived push credential for one run.
#
# A worker has to push its results somewhere, which means handing an
# unsupervised session write access. A personal SSH key is the operator, and
# reaches every repository the operator reaches; that is the thing this exists
# to avoid handing over.
#
# A GitHub App installation token is narrower in three ways at once. It reaches
# only the repositories named here, it holds only the permissions named here,
# and it expires in an hour whether or not anyone remembers to revoke it. A8
# asks that the credential die with the run — with this it dies on a clock
# instead of on our care.
#
# What it does not do is constrain the operation. No credential GitHub issues
# can refuse a force-push. That refusal comes from a ruleset on the target
# repository, which is A9 and a separate question.
#
# The app's private key is the long-lived secret and stays on the host. Only
# the minted token crosses to a worker, over stdin, the same way the
# subscription token does (`docs/developer/worker-vm.md`).

set -euo pipefail

usage() {
  cat <<'EOF'
Usage: spike-push-token --app-id ID --private-key FILE --repo OWNER/NAME
                        [--permissions JSON] [--jwt-only]

Prints one installation token on stdout and nothing else. Everything
informational goes to stderr, so the token can be piped straight into a worker.

Required:
  --app-id       The app's numeric id, from its settings page.
  --private-key  Path to the .pem GitHub gave you when you generated a key.
                 A path rather than the key itself: the key must not reach
                 argv, and openssl needs a file to sign with.
  --repo         OWNER/NAME. Both finds the installation and scopes the token,
                 so a token minted for one repository cannot push to another
                 the app happens to be installed on.

Optional:
  --permissions  JSON object narrowing the token further, e.g.
                 '{"contents":"write"}' (the default). It can only narrow:
                 asking for more than the installation holds is refused.
  --jwt-only     Stop after signing the app JWT and print that instead. It
                 proves the PEM signs, and it is the seam the test suite works
                 against. It checks nothing else: any numeric app id signs, and
                 nothing here compares a clock to GitHub's.

                 Handle its output more carefully than a token, not less. The
                 app JWT mints tokens for every installation the app has, so it
                 is the wider credential of the two.

The token expires in one hour. Nothing revokes it, because nothing has to.
EOF
}

die() {
  echo "spike-push-token: $1" >&2
  exit 2
}

app_id=""
private_key=""
repo=""
permissions='{"contents":"write"}'
jwt_only=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --*) [[ $# -ge 2 || $1 == --help || $1 == --jwt-only ]] || die "$1 needs a value" ;;
  esac

  case "$1" in
    --app-id) app_id="${2:-}"; shift 2 ;;
    --private-key) private_key="${2:-}"; shift 2 ;;
    --repo) repo="${2:-}"; shift 2 ;;
    --permissions) permissions="${2:-}"; shift 2 ;;
    --jwt-only) jwt_only="yes"; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ -n $app_id ]] || { usage >&2; die "--app-id is required"; }
[[ -n $private_key ]] || { usage >&2; die "--private-key is required"; }
[[ $app_id =~ ^[0-9]+$ ]] || die "--app-id must be numeric, got: $app_id"
[[ -f $private_key ]] || die "private key not found: $private_key"
[[ -n $jwt_only || -n $repo ]] || { usage >&2; die "--repo is required"; }
# Anchored on both sides: `owner/name/extra` would otherwise split into an owner
# and a name containing a slash, and go on to request a repository by that name.
[[ -z $repo || $repo =~ ^[^/]+/[^/]+$ ]] || die "--repo must be OWNER/NAME, got: $repo"
# Checked here rather than where it is used, which is after an API call has
# already been spent on the installation lookup.
jq -e 'type == "object"' <<<"$permissions" >/dev/null 2>&1 ||
  die "--permissions must be a JSON object, got: $permissions"

for tool in openssl curl jq; do
  command -v "$tool" >/dev/null || die "$tool not found on PATH"
done

# Base64url, which is base64 with two characters swapped and the padding
# dropped. JWTs are not ordinary base64 and a stray '=' is rejected silently
# at the far end, which reads as a bad key rather than a bad encoding.
b64url() {
  openssl base64 -A | tr '+/' '-_' | tr -d '='
}

now="$(date +%s)"
# Backdated a minute against clock skew between here and GitHub, and expiring
# well inside the ten minutes GitHub accepts. A JWT this short is not worth
# protecting like the key that signs it, but it is still a bearer credential,
# so it never reaches argv either.
header='{"alg":"RS256","typ":"JWT"}'
payload="$(jq -n -c \
  --argjson iat "$((now - 60))" \
  --argjson exp "$((now + 540))" \
  --arg iss "$app_id" \
  '{iat: $iat, exp: $exp, iss: $iss}')"

signing_input="$(printf '%s' "$header" | b64url).$(printf '%s' "$payload" | b64url)"
signature="$(printf '%s' "$signing_input" |
  openssl dgst -sha256 -sign "$private_key" -binary | b64url)" ||
  die "could not sign with $private_key; is it the app's PEM?"
jwt="$signing_input.$signature"

if [[ -n $jwt_only ]]; then
  printf '%s\n' "$jwt"
  exit 0
fi

# curl reads its headers from a config file on stdin, which is a pipe rather
# than a file or an argument. Passing -H "Authorization: Bearer $jwt" would put
# a live credential into argv, where `ps` on a shared host would show it. gh is
# not used here for the same reason plus a simpler one: it sends its own
# authorization header, which is the operator's, and that is the identity this
# whole exercise exists to keep out of the loop.
#
# The status code is appended to the body rather than checked by --fail, so a
# 401 from a key that is not this app's can be told apart from a 404 for a
# repository the app was never installed on. Both were one message before, and
# the message named the likelier-sounding cause rather than the likelier one.
api() {
  local method="$1" path="$2" body="${3:-}"
  local args=(--silent --show-error
    --write-out '\n%{http_code}'
    --request "$method"
    --header "Accept: application/vnd.github+json"
    --header "X-GitHub-Api-Version: 2022-11-28"
    "https://api.github.com$path")
  [[ -z $body ]] || args+=(--data "$body")
  printf 'header = "Authorization: Bearer %s"\n' "$jwt" | curl --config - "${args[@]}"
}

# Splits the trailing status line off, leaving the body in API_BODY. The body is
# never printed: an error response echoes nothing secret today, but it is a
# response to a request carrying a credential and is not worth the habit.
api_call() {
  local response
  response="$(api "$@")" || die "could not reach api.github.com"
  API_STATUS="${response##*$'\n'}"
  API_BODY="${response%$'\n'*}"
}

owner="${repo%%/*}"
name="${repo##*/}"

api_call GET "/repos/$owner/$name/installation"
case "$API_STATUS" in
  200) ;;
  401) die "GitHub refused the app JWT; check --app-id $app_id against the key in $private_key" ;;
  404) die "the app is not installed on $repo, or the repository does not exist" ;;
  *) die "unexpected status $API_STATUS looking up the installation for $repo" ;;
esac

installation_id="$(jq -r '.id // empty' <<<"$API_BODY")" ||
  die "the installation lookup did not return JSON"
[[ -n $installation_id ]] || die "the installation response carried no id"

request="$(jq -n -c \
  --arg name "$name" \
  --argjson permissions "$permissions" \
  '{repositories: [$name], permissions: $permissions}')"

api_call POST "/app/installations/$installation_id/access_tokens" "$request"
case "$API_STATUS" in
  201) ;;
  422) die "GitHub refused the scope; --permissions asks for more than the installation on $repo holds" ;;
  *) die "unexpected status $API_STATUS minting a token for installation $installation_id" ;;
esac

token="$(jq -r '.token // empty' <<<"$API_BODY")" ||
  die "the token response was not JSON"
[[ -n $token ]] || die "the token response carried no token"

echo "spike-push-token: minted for $repo, installation $installation_id, expires in one hour" >&2
printf '%s\n' "$token"

#!/usr/bin/env bats

setup() {
  load test_helper
  common_setup
  REQUEST_SCRIPT="$BATS_TEST_TMPDIR/request.sh"
  SCRIPT="$BATS_TEST_TMPDIR/github_app_token.sh"
  step_script "$BATS_TEST_DIRNAME/../.github/actions/github_app_token/action.yml" request >"$REQUEST_SCRIPT"
  step_script "$BATS_TEST_DIRNAME/../.github/actions/github_app_token/action.yml" token >"$SCRIPT"

  export KEY="$BATS_TEST_TMPDIR/key.pem"
  openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$KEY" 2>/dev/null

  stub date 'echo 1700000000'
  # Signs the digest with KEY like Cloud KMS, finds installation 123 and creates a token, failing with the status in KMS_STATUS, INSTALLATION_STATUS or
  # TOKEN_STATUS, and records the request bodies in $STUBS/curl.data
  # shellcheck disable=SC2016 # expanded by the stub
  stub curl '
while (($#)); do
  case $1 in
    --data) data=$2; shift ;;
    http*) url=$1 ;;
  esac
  shift
done
printf "%s\n" "${data:-}" >>"$STUBS/curl.data"
case $url in
  *:asymmetricSign)
    status=${KMS_STATUS:-200}
    body="{\"signature\":\"$(jq -r .digest.sha256 <<< "$data" | openssl base64 -d -A | openssl pkeyutl -sign -inkey "$KEY" -pkeyopt digest:sha256 | openssl base64 -A)\"}"
    [ "$status" = 200 ] || body="{\"error\":{\"code\":$status,\"message\":\"Permission denied on the key\"}}" ;;
  */installation)
    status=${INSTALLATION_STATUS:-200}
    body="{\"id\":123}"
    [ "$status" = 200 ] || body="{\"message\":\"Not Found\"}" ;;
  */access_tokens)
    status=${TOKEN_STATUS:-201}
    body="{\"token\":\"ghs_example\",\"expires_at\":\"2023-11-14T23:13:20Z\"}"
    [ "$status" = 201 ] || body="{\"message\":\"The permissions requested are not granted to this installation.\"}" ;;
esac
printf "%s\n%s" "$body" "$status"'
  touch "$STUBS/curl.data"
  export STUBS

  export APP_ID=123456 GCP_ACCESS_TOKEN=ya29.example GITHUB_API_URL=https://api.github.com OWNER=example \
    KMS_KEY_VERSION=projects/example/locations/europe-west4/keyRings/example/cryptoKeys/github-app/cryptoKeyVersions/1 \
    GITHUB_REPOSITORY=example/current REPOSITORIES="" PERMISSIONS='{"contents": "read"}' \
    BODY='{"repositories":["repository-a"],"permissions":{"contents":"write"}}' GITHUB_OUTPUT="$BATS_TEST_TMPDIR/github_output"
  touch "$GITHUB_OUTPUT"
}

# Print the JSON Web Token sent to GitHub
jwt() {
  grep -m 1 -oE 'Bearer [^ ]+ .*api\.github\.com' "$STUBS/curl.calls" | cut -d ' ' -f 2
}

# Decode a base64url-encoded string
base64url_decode() {
  local value
  value=$(tr -- '-_' '+/' <<< "$1")
  while ((${#value} % 4)); do value+="="; done
  openssl base64 -d -A <<< "$value"
}

@test "the scripts pass shellcheck" {
  run shellcheck --shell=bash "$REQUEST_SCRIPT" "$SCRIPT"
  assert_success
}

@test "an empty repositories restricts the token to the current repository" {
  run bash "$REQUEST_SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_OUTPUT")" 'body={"repositories":["current"],"permissions":{"contents":"read"}}'
}

@test "restricts the token to the repositories and permissions" {
  REPOSITORIES=$'repository-a, repository-b\nrepository-c' PERMISSIONS='{"contents": "write", "pull_requests": "write"}' run bash "$REQUEST_SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_OUTPUT")" \
    'body={"repositories":["repository-a","repository-b","repository-c"],"permissions":{"contents":"write","pull_requests":"write"}}'
}

@test "only '*' gives all repositories of the installation and all permissions of the App" {
  REPOSITORIES=' * ' PERMISSIONS='*' run bash "$REQUEST_SCRIPT"
  assert_success
  assert_equal "$(cat "$GITHUB_OUTPUT")" 'body={}'
}

@test "repositories made only of separators fail" {
  REPOSITORIES=' , ' run bash "$REQUEST_SCRIPT"
  assert_failure
  assert_output "::error::Input repositories must name at least one repository or be '*', not ' , '"
  assert_equal "$(cat "$GITHUB_OUTPUT")" ""
}

@test "a multi-line input is escaped in the error" {
  REPOSITORIES=$'repository-a\r\n*' run bash "$REQUEST_SCRIPT"
  assert_failure
  assert_output "::error::Input repositories must be '*' alone for all repositories of the installation, not 'repository-a%0D%0A*'"
}

@test "'*' must be the only repository" {
  REPOSITORIES='*, repository-a' run bash "$REQUEST_SCRIPT"
  assert_failure
  assert_output "::error::Input repositories must be '*' alone for all repositories of the installation, not '*, repository-a'"
}

@test "permissions must be a non-empty JSON object or '*'" {
  local permissions
  for permissions in '' 'contents: write' '{}' '["contents"]'; do
    PERMISSIONS=$permissions run bash "$REQUEST_SCRIPT"
    assert_failure
    assert_output "::error::Input permissions must be a non-empty JSON object or '*', not '$permissions'"
  done
  assert_equal "$(cat "$GITHUB_OUTPUT")" ""
}

@test "signs the token with the key version through the Cloud KMS API" {
  run bash "$SCRIPT"
  assert_success
  run grep -c ":asymmetricSign$" "$STUBS/curl.calls"
  assert_output 1
  run grep -F -e "--header Authorization: Bearer ya29.example" "$STUBS/curl.calls"
  assert_output --partial "https://cloudkms.googleapis.com/v1/$KMS_KEY_VERSION:asymmetricSign"
}

@test "the JSON Web Token is a valid RS256 token of the App, backdated and valid for less than 10 minutes" {
  run bash "$SCRIPT"
  assert_success
  local token header payload signature
  token=$(jwt)
  IFS=. read -r header payload signature <<< "$token"
  assert_equal "$(base64url_decode "$header")" '{"alg":"RS256","typ":"JWT"}'
  assert_equal "$(base64url_decode "$payload")" '{"iat":1699999940,"exp":1700000540,"iss":123456}'
  base64url_decode "$signature" >"$BATS_TEST_TMPDIR/signature"
  openssl pkey -in "$KEY" -pubout -out "$BATS_TEST_TMPDIR/public.pem"
  run openssl dgst -sha256 -verify "$BATS_TEST_TMPDIR/public.pem" -signature "$BATS_TEST_TMPDIR/signature" <(printf '%s.%s' "$header" "$payload")
  assert_output "Verified OK"
}

@test "a client ID is the issuer as a string" {
  APP_ID=Iv23liExample run bash "$SCRIPT"
  assert_success
  run base64url_decode "$(jwt | cut -d . -f 2)"
  assert_output --partial '"iss":"Iv23liExample"'
}

@test "creates a token of the owner's installation with the validated request" {
  run bash "$SCRIPT"
  assert_success
  run grep -oE 'https://api\.github\.com/[^ ]+' "$STUBS/curl.calls"
  assert_output "https://api.github.com/users/example/installation
https://api.github.com/app/installations/123/access_tokens"
  assert_equal "$(tail -n 1 "$STUBS/curl.data")" "$BODY"
  assert_equal "$(cat "$GITHUB_OUTPUT")" "token=ghs_example
installation_id=123
expires_at=2023-11-14T23:13:20Z"
}

@test "masks the JSON Web Token and the installation token" {
  run bash "$SCRIPT"
  assert_success
  assert_line "::add-mask::$(jwt)"
  assert_line "::add-mask::ghs_example"
}

@test "a failed signature fails with the error of Cloud KMS" {
  KMS_STATUS=403 run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Signing the JSON Web Token with $KMS_KEY_VERSION failed with HTTP 403: Permission denied on the key"
  assert_equal "$(cat "$GITHUB_OUTPUT")" ""
}

@test "a missing installation fails with the error of GitHub" {
  INSTALLATION_STATUS=404 run bash "$SCRIPT"
  assert_failure
  assert_line --partial "::error::Finding the installation of GitHub App 123456 on example failed with HTTP 404: Not Found"
  run grep -c access_tokens "$STUBS/curl.calls"
  assert_output 0
}

@test "a refused token fails with the error of GitHub" {
  TOKEN_STATUS=422 run bash "$SCRIPT"
  assert_failure
  assert_line --partial "failed with HTTP 422: The permissions requested are not granted to this installation."
  assert_equal "$(cat "$GITHUB_OUTPUT")" ""
}

@test "a multi-line error response which is not JSON is escaped in the error" {
  stub curl 'printf "Bad gateway: 100%% down\nRetry later\n502"'
  run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Signing the JSON Web Token with $KMS_KEY_VERSION failed with HTTP 502: Bad gateway: 100%25 down%0ARetry later"
}

@test "a request without a response fails" {
  stub curl 'exit 6'
  run bash "$SCRIPT"
  assert_failure
  assert_output "::error::Signing the JSON Web Token with $KMS_KEY_VERSION failed: no response"
}

#!/usr/bin/env bash
# fake-curl.sh: the stand-in for curl ON THE HOST in the sign-in cases of
# test/e2e. The CLI under test asks Anthropic two things with a login's access
# token: whose login it is (GET /api/oauth/profile, before a harvest writes it
# into an account) and how much of its limits it has used (GET /api/oauth/usage).
# A test login is made up, so the real endpoints would only refuse it. This file
# answers both from a directory the harness fills and sends nothing anywhere.
#
# It answers only the exact call shape the CLI makes: `curl --config -` with the
# request on stdin. Any other call goes to the real curl, unless it names an
# Anthropic host, which is refused: no test may send a made-up bearer out.
#
# The directory is the one this file sits in:
#   profiles/<access token>   the JSON body to answer a profile request with (200).
#                             No such file answers 401, as an unknown token would get
#   usage/<access token>      the same for a usage request
#   down                      while this file exists no question is answered: the
#                             call ends like a curl that could not connect. It is
#                             a machine that is offline, or an Anthropic that
#                             cannot be reached
#   requests.log              one line per request: epoch, path, bearer. The harness
#                             reads it to prove which token went to which endpoint
#                             and that an expired one never left the host
#
# bash 3.2, BSD and GNU tools.
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REAL=""
for c in /usr/bin/curl /bin/curl /usr/local/bin/curl /opt/homebrew/bin/curl; do
  [ -x "$c" ] && { REAL="$c"; break; }
done

if [ $# -eq 2 ] && [ "$1" = "--config" ] && [ "$2" = "-" ]; then
  cfg="$(cat)"
  url="$(printf '%s\n' "$cfg" | sed -n 's/^url = "\(.*\)"$/\1/p' | head -n 1)"
  tok="$(printf '%s\n' "$cfg" | sed -n 's/^header = "Authorization: Bearer \(.*\)"$/\1/p' | head -n 1)"
  wants_code=0
  case "$cfg" in *'write-out = '*) wants_code=1 ;; esac
  case "$tok" in
    ''|*[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-]*) tokfile="" ;;
    *) tokfile="$tok" ;;
  esac
  kind=""
  case "$url" in
    https://api.anthropic.com/api/oauth/profile) kind="profiles" ;;
    https://api.anthropic.com/api/oauth/usage*) kind="usage" ;;
  esac
  if [ -f "$D/down" ]; then
    printf '%s %s %s unreachable\n' "$(date +%s)" "${url#https://api.anthropic.com}" "$tok" >> "$D/requests.log"
    exit 7
  fi
  printf '%s %s %s\n' "$(date +%s)" "${url#https://api.anthropic.com}" "$tok" >> "$D/requests.log"
  if [ -z "$kind" ]; then
    # An address this stand-in does not know. Nothing is sent.
    exit 7
  fi
  if [ -n "$tokfile" ] && [ -f "$D/$kind/$tokfile" ]; then
    cat "$D/$kind/$tokfile"
    code=200
  else
    printf '{"type":"error","error":{"type":"authentication_error","message":"stand-in: unknown token"}}'
    code=401
  fi
  [ "$wants_code" = 1 ] && printf '\n%s' "$code"
  exit 0
fi

for a in "$@"; do
  case "$a" in
    *anthropic.com*|*claude.ai*|*claude.com*)
      printf 'fake-curl: refused, a test never calls %s\n' "$a" >&2
      printf '%s REFUSED %s\n' "$(date +%s)" "$a" >> "$D/requests.log"
      exit 7 ;;
  esac
done
[ -n "$REAL" ] || { echo "fake-curl: no real curl on this host" >&2; exit 127; }
exec "$REAL" "$@"

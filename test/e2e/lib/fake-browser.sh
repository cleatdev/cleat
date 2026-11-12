#!/usr/bin/env bash
# fake-browser.sh: the stand-in for the host's browser opener (open, xdg-open)
# in the sign-in cases of test/e2e. It never loads the page it is handed. It
# keeps the URL, then plays what a browser does at the end of a sign-in: one
# GET to the loopback redirect_uri with a code and the state of that URL.
#
# The directory it works in is the one this file sits in, beside a file
# named play. With no play file it refuses, as the harness's plain stand-in does.
#
#   play holds lines of key=value:
#     code=<the made-up code to hand back>        default e2e-made-up-code
#     state=echo | wrong                          default echo
#     method=GET | POST5M                         default GET (POST5M sends a 5 MB body)
#     max_time=<seconds the browser waits>        default 30
#     delay=<seconds before it calls>             default 0 (a person takes that
#                                                 long on the sign-in page)
#
# What it leaves in the directory:
#   opened.log     every URL it was handed, one per line
#   callback.url   the URL it called
#   reply.status   "<http code> <bytes of body> <seconds>" or "curl-failed <rc>"
#   reply.headers  the response headers
#   reply.body     the response body
#   done           written last, when the reply is complete
#
# bash 3.2, BSD and GNU tools, no python on the host.
D="$(cd "$(dirname "$0")" && pwd)"
url="${1:-}"
printf '%s\n' "$url" >> "$D/opened.log"
[ -f "$D/play" ] || exit 1
get() { sed -n "s/^$1=//p" "$D/play" | head -n 1; }
code="$(get code)"; [ -n "$code" ] || code="e2e-made-up-code"
smode="$(get state)"; [ -n "$smode" ] || smode="echo"
method="$(get method)"; [ -n "$method" ] || method="GET"
maxt="$(get max_time)"; [ -n "$maxt" ] || maxt=30
delay="$(get delay)"
case "$delay" in ''|*[!0-9]*) delay=0 ;; esac
q="${url#*\?}"
param() { printf '%s' "$q" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n 1; }
enc="$(param redirect_uri)"
state="$(param state)"
[ "$smode" = wrong ] && state="e2e-wrong-state"
# %XX to bytes, the way the CLI under test decodes it.
redir="$(printf '%b' "${enc//%/\\x}")"
case "$redir" in
  http://localhost:*|http://127.0.0.1:*) ;;
  *) printf 'no loopback redirect_uri in %s\n' "$url" > "$D/reply.status"; : > "$D/done"; exit 0 ;;
esac
# The real curl, found past any stand-in that sits beside this file.
REAL=""
for c in /usr/bin/curl /bin/curl /usr/local/bin/curl /opt/homebrew/bin/curl; do
  [ -x "$c" ] && { REAL="$c"; break; }
done
[ -n "$REAL" ] || { printf 'no curl on this host\n' > "$D/reply.status"; : > "$D/done"; exit 0; }
cb="$redir?code=$code&state=$state"
printf '%s\n' "$cb" > "$D/callback.url"
rm -f "$D/done" "$D/reply.status" "$D/reply.headers" "$D/reply.body"
(
  [ "$delay" = 0 ] || sleep "$delay"
  if [ "$method" = POST5M ]; then
    head -c 5242880 /dev/zero > "$D/post.body"
    out="$("$REAL" -sS -m "$maxt" -o "$D/reply.body" -D "$D/reply.headers" -w '%{http_code} %{size_download} %{time_total}' --data-binary "@$D/post.body" "$cb" 2>"$D/reply.err")"
    rc=$?
    rm -f "$D/post.body"
  else
    out="$("$REAL" -sS -m "$maxt" -o "$D/reply.body" -D "$D/reply.headers" -w '%{http_code} %{size_download} %{time_total}' "$cb" 2>"$D/reply.err")"
    rc=$?
  fi
  if [ "$rc" = 0 ]; then printf '%s\n' "$out" > "$D/reply.status"; else printf 'curl-failed %s %s\n' "$rc" "$out" > "$D/reply.status"; fi
  : > "$D/done"
) </dev/null >/dev/null 2>&1 &
exit 0

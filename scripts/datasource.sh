#!/bin/bash
# Read or set Sales' data-source switch (Script Property SALES_DATA_SOURCE) on the LIVE app.
#   bash scripts/datasource.sh           # read only: prints the current value
#   bash scripts/datasource.sh api       # read past days, today and Core data from gx-api (Cloudflare)
#   bash scripts/datasource.sh sheets    # ROLLBACK: back to GX Core's Sheets cache, no deploy
#   bash scripts/datasource.sh check     # run ?action=loadprobe (month to date, no cache) for every
#                                        # store and say whether any read fell back to Sheets
#   bash scripts/datasource.sh check 2026-11-17   # same, from that date: a range no browser asked
#                                        # for, so Sales' 1-hour settled-days cache cannot answer it
# Cutover rule (Sky, 2026-11-24): flip to api only after gx-api /v1/health shows 14 clean days AND
# Sky says yes in chat. Uses the app's ?action=datasource route (dutchie_proxy.gs), secret-gated.
# The live /exec address is read from GX Core config, the same way gxengine.sh finds it.
cd "$(dirname "$0")/.." || exit 1
GXCORE="https://script.google.com/macros/s/AKfycbx9mjeCBbDpxNYaqBv2hyZaO1hpbGG6PZM9AebFdwl0UwkdtRCGSWrH-8ohEtdF1K_6/exec"

case "$1" in
  ""|api|sheets|check) ;;
  *) echo "usage: bash scripts/datasource.sh [api|sheets|check]"; exit 2 ;;
esac
if [ ! -f .gx_deploy_secret ]; then echo "! no .gx_deploy_secret here"; exit 1; fi
SEC=$(tr -d '\n' < .gx_deploy_secret)

# The /exec second hop intermittently serves an HTML error page: retry until the reply is JSON.
fetch() {
  local out=""
  for _ in 1 2 3 4 5; do
    out=$(curl -sL --http1.1 --max-time 25 "$1")
    if printf '%s' "$out" | python3 -c "import json,sys; json.load(sys.stdin)" 2>/dev/null; then
      printf '%s' "$out"; return 0
    fi
    sleep 2
  done
  echo '{"ok":false,"error":"no JSON reply after 5 tries"}'; return 1
}

EXEC=""
for k in cfg.salesEngineUrl cfg.salesExecUrl; do
  EXEC=$(fetch "$GXCORE?action=config&key=$k" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin); v=d.get('value') or ''
    print(v if d.get('ok') and str(v).startswith('https://') else '')
except Exception: print('')")
  [ -n "$EXEC" ] && break
done
if [ -z "$EXEC" ]; then echo "! could not find Sales' live address in GX Core config"; exit 1; fi

if [ "$1" = "check" ]; then
  echo "now:  $(fetch "$EXEC?action=datasource&secret=$SEC")"
  # Six stores uncached can approach the execution limit, so ask one store per call.
  for s in Bend Center Commercial Hillsboro "Portland%20Rd" "River%20Rd"; do
    fetch "$EXEC?action=loadprobe&store=$s&nocache=1${2:+&from=$2}&secret=$SEC" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
except Exception:
    print('  ! no JSON reply'); sys.exit(0)
rows = d if isinstance(d, list) else (d.get('stores') or d.get('results') or [d])
for r in rows:
    marks = r.get('marks') or []
    steps = [str(m.get('step')) for m in marks]
    fb = [m for m in marks if 'fallback' in str(m.get('step'))]
    src = ('FALLBACK ' + json.dumps(fb)) if fb else 'api' if 'settled_source_api' in steps \
        else 'cache (1h, source not shown)' if 'settled_cache_hit' in steps else 'sheets'
    print('  %-12s net_sales=%s settled_days=%s settled_from=%s error=%s' % (
        r.get('store'), r.get('net_sales'), r.get('settled_days'), src, r.get('error')))"
  done
  exit 0
fi

if [ -n "$1" ]; then
  echo "set:  $(fetch "$EXEC?action=datasource&set=$1&secret=$SEC")"
fi
echo "now:  $(fetch "$EXEC?action=datasource&secret=$SEC")"

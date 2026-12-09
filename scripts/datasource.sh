#!/bin/bash
# Read or set Sales' data-source switch (Script Property SALES_DATA_SOURCE) on the LIVE app.
#   bash scripts/datasource.sh           # read only: prints the current value
#   bash scripts/datasource.sh api       # read past days, today and Core data from gx-api (Cloudflare)
#   bash scripts/datasource.sh sheets    # ROLLBACK: back to GX Core's Sheets cache, no deploy
# Cutover rule (Sky, 2026-11-24): flip to api only after gx-api /v1/health shows 14 clean days AND
# Sky says yes in chat. Uses the app's ?action=datasource route (dutchie_proxy.gs), secret-gated.
# The live /exec address is read from GX Core config, the same way gxengine.sh finds it.
cd "$(dirname "$0")/.." || exit 1
GXCORE="https://script.google.com/macros/s/AKfycbx9mjeCBbDpxNYaqBv2hyZaO1hpbGG6PZM9AebFdwl0UwkdtRCGSWrH-8ohEtdF1K_6/exec"

case "$1" in
  ""|api|sheets) ;;
  *) echo "usage: bash scripts/datasource.sh [api|sheets]"; exit 2 ;;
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

if [ -n "$1" ]; then
  echo "set:  $(fetch "$EXEC?action=datasource&set=$1&secret=$SEC")"
fi
echo "now:  $(fetch "$EXEC?action=datasource&secret=$SEC")"

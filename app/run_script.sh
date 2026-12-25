#!/bin/sh
# usage: run_script.sh "<script>" <wait seconds> [extra env json fragment]
cd "$(dirname "$0")/.."
U=${UDID:-$(cat app/.udid 2>/dev/null)}; B=com.skydivepad.proto.a7k2
[ -n "$U" ] || { echo "Set UDID=<your iPad id> or write it to app/.udid"; exit 1; }
python3 - "$1" "$3" > .ictl/env.json <<'PY'
import json,sys
e={"SKYDIVE_SCRIPT":sys.argv[1]}
if len(sys.argv)>2 and sys.argv[2]: e.update(json.loads(sys.argv[2]))
print(json.dumps(e))
PY
xcrun devicectl device process launch --device $U --terminate-existing --environment-variables "$(cat .ictl/env.json)" $B 2>&1 | tail -1
sleep "${2:-30}"
rm -rf .ictl/s1; mkdir -p .ictl/s1
xcrun devicectl device copy from --device $U --domain-type appDataContainer --domain-identifier $B --source Documents/script.txt --destination .ictl/s1/script.txt >/dev/null 2>&1
cut -c1-600 .ictl/s1/script.txt

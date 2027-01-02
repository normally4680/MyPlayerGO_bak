#!/bin/bash
# What only a PC sets (a server's several addresses, hearts of songs) goes through
# the phone and back unharmed, also with a PC of an earlier version on the account.
# usage: lines-test.sh <simulator> <run-ui-test> <run-unit-test> [checkout of the earlier version]
# The commands run one test of AccountTests by its name, as for sync-test.sh.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sim=${1:?simulator}; ui=${2:?command}; unit=${3:?command}; old=${4:-}
export PATH="$PATH:$HOME/.local/bin:/usr/local/go/bin:/opt/homebrew/bin" LINES=1 PROTO=WebDAV
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
(cd "$here" && go build -o "$work/new" ./cmd/labsync) || exit 1
[ -z "$old" ] || (cd "$old/ios/testlab" && go build -o "$work/old" ./cmd/labsync) || exit 1
xcrun simctl bootstatus "$sim" -b > /dev/null 2>&1
folder=/labsync-WebDAV; app=io.github.whitebr1ck.myplayergo.ios; bad=0
id=$(xcrun simctl list devices | grep " $sim (" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' | head -1)
pc() { "$work/new" -data "$work/pc" -folder "$folder" "$@" > "$work/pc.json" || { echo "  PC: $*: failed"; bad=1; }; }
# The earlier PC's data, opened by this version.
updated() { "$work/new" -data "$work/pc-old" -folder "$folder" "$@" > "$work/updated.json" || { echo "  updated PC: $*: failed"; bad=1; }; }
earlier() { "$work/old" -data "$work/pc-old" -folder "$folder" "$@" > "$work/old.json" || { echo "  earlier PC: $*: failed"; bad=1; }; }
phone() { "$1" "$2" > "$work/t.log" 2>&1 || { echo "  phone: $2 failed"; tail -5 "$work/t.log"; bad=1; }; }
phone_state() {
  python3 - "$(xcrun simctl get_app_container "$id" $app data)/Library/Application Support/data" > "$work/phone.json" <<'P'
import glob,json,sys
d=sys.argv[1]; me=json.load(open(d+'/accounts/accounts.json'))['active']; s=json.load(open(f'{d}/accounts/{me}/state.json'))
print(json.dumps({'schema':s.get('schemaVersion'),'songs':[x['title'] for x in s.get('songs') or []],'history':len(s.get('history') or []),
 'servers':[{'name':x['name'],'user':x.get('username',''),'host':x['host'],'home':x.get('libraryPaths') or [],'lines':[l.get('name','')+' '+l['host'] for l in x.get('lines') or []]} for x in s.get('servers') or []]}))
P
}
want() { if python3 -c "
import json,sys
s=json.load(open('$work/$2.json')); l=next((x for x in s['servers'] if x['name']=='Lab Lines'),{})
sys.exit(0 if ($3) else 1)"; then echo "  ok     $1"; else echo "  WRONG  $1"; head -c 1800 "$work/$2.json"; echo; bad=1; fi; }
only="s['pc']==['LAB360','true 1']"
both="l.get('lines')==['Home 127.0.0.1','Away localhost']"; hearts="sorted(s['songs'])==['PC song','Server song']"

echo "== a PC of this version makes the account, a fresh phone signs in"
"$work/new" -data "$work/pc" -folder "$folder" clean 2>/dev/null
pc new anna geheim7; pc lines; pc set pc LAB360; pc sync; want "the PC has them" pc "$both and $hearts"
phone "$ui" testPhoneSignsIn; phone_state
want "both addresses arrive" phone "$both and l['user']=='test'"; want "both hearts arrive" phone "$hearts"
echo "== the phone changes its servers and settings"
phone "$unit" testPhoneChangesItsServers; phone_state; pc sync
want "the phone keeps them" phone "$both and $hearts and l['home']==['/phone']"
want "the PC keeps them" pc "$both and $hearts and l['host']=='localhost'"
want "and what only a PC has among the settings" pc "$only"
if [ -n "$old" ]; then
  echo "== a PC of the earlier version joins and changes something"
  earlier join anna geheim7; earlier play smb://127.0.0.1/media/电影/old-pc.mkv 300; earlier set accent blue; earlier sync
  phone "$ui" testPhoneSyncsNow; phone_state; pc sync
  want "the phone keeps them" phone "$both and $hearts"
  want "the PC keeps them, with what the earlier one watched" pc "$both and $hearts and any('old-pc' in h['path'] for h in s['history'])"
  echo "== the earlier PC goes on once more, then it is updated"
  earlier play smb://127.0.0.1/media/电影/old-pc.mkv 400; earlier sync; pc sync
  want "the PC still has them" pc "$both and $hearts"; want "its own settings too" pc "$only"
  updated sync
  want "the updated PC gets them" updated "$both and $hearts"
fi
echo "== all addresses but the first are removed on purpose"
pc unlines; pc sync; phone "$ui" testPhoneSyncsNow; phone_state
want "gone on the phone, the server stays" phone "l.get('lines')==[] and l['host']=='127.0.0.1' and l['user']=='test' and $hearts"
if [ -n "$old" ]; then updated sync; want "gone on the updated PC" updated "l.get('lines')==[] and l['host']=='127.0.0.1' and $hearts"; fi
pc sync; want "they don't come back" pc "l.get('lines')==[] and $hearts"
[ $bad = 0 ] && echo "all right" || echo "WRONG"; exit $bad

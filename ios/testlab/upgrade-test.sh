#!/bin/bash
# The app of an earlier version is replaced by this one, on an account whose PC
# is still of the earlier version: nothing is lost on either side.
# usage: upgrade-test.sh <simulator> <run-ui-test of the earlier app> <run-ui-test> <checkout of the earlier version>
# The commands run one test of AccountTests by its name, as for sync-test.sh.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
sim=${1:?simulator}; before=${2:?command}; ui=${3:?command}; old=${4:?checkout}
export PATH="$PATH:$HOME/.local/bin:/usr/local/go/bin:/opt/homebrew/bin" PROTO=WebDAV
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
(cd "$old/ios/testlab" && go build -o "$work/old" ./cmd/labsync) || exit 1
id=$(xcrun simctl list devices | grep " $sim (" | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/' | head -1)
xcrun simctl bootstatus "$id" -b > /dev/null 2>&1
folder=/labsync-WebDAV; app=io.github.whitebr1ck.myplayergo.ios; film=smb://127.0.0.1/media/电影/pc-film.mkv; bad=0
pc() { "$work/old" -data "$work/pc" -folder "$folder" "$@" > "$work/pc.json" || { echo "  earlier PC: $*: failed"; bad=1; }; }
phone() { "$1" "$2" > "$work/t.log" 2>&1 || { echo "  phone: $2 failed"; tail -5 "$work/t.log"; bad=1; }; }
phone_state() {
  python3 - "$(xcrun simctl get_app_container "$id" $app data)/Library/Application Support/data" > "$work/phone.json" <<'P'
import glob,json,sys
d=sys.argv[1]; a=json.load(open(d+'/accounts/accounts.json')); me=a['active']; s=json.load(open(f'{d}/accounts/{me}/state.json')); m={}
for f in glob.glob(d+'/*.json'):
    try: v=json.load(open(f))
    except Exception: continue
    if isinstance(v,dict): m.update(v)
p=[x for x in a['profiles'] if x['id']==me][0]
print(json.dumps({'schema':s.get('schemaVersion'),'machine':m.get('schemaVersion'),'history':[{'path':h['path'],'position':h['positionSec']} for h in s.get('history') or []],'favorites':s.get('favoriteIds') or [],
 'servers':[[x['name'],x.get('username',''),x.get('needsLogin',False)] for x in s.get('servers') or []],'accent':s.get('settings',{}).get('accent'),'theme':s.get('settings',{}).get('theme'),'error':p.get('syncError',''),
 'vr':[e.get('enabled') for e in (m.get('extensions') or []) if e['id']=='ext-vr-player']}))
P
}
want() { if python3 -c "
import json,sys
s=json.load(open('$work/$2.json')); pos=lambda p: next((h['position'] for h in s['history'] if h['path']==p),None); film='$film'
sys.exit(0 if ($3) else 1)"; then echo "  ok     $1"; else echo "  WRONG  $1"; head -c 1800 "$work/$2.json"; echo; bad=1; fi; }
structure() { python3 -c "import json;s=json.load(open('$work/phone.json'));print(s['schema'],s['machine'])"; }

echo "== the earlier app signs in to the earlier PC's account"
"$work/old" -data "$work/pc" -folder "$folder" clean 2>/dev/null
pc new anna geheim7; phone "$before" testPhoneSignsIn; phone_state
want "it has everything" phone "pos(film)==600 and 'pc-1' in s['favorites'] and len(s['servers'])==2"
was=$(structure); echo "         structure (account, device): $was"
echo "== the new app over it, before the PC changes anything"
phone "$ui" testPhoneSyncsNow; phone_state
want "nothing is lost" phone "pos(film)==600 and 'pc-1' in s['favorites'] and s['accent']=='teal' and s['theme']=='dark' and len(s['servers'])==2 and all(v[1]=='test' and not v[2] for v in s['servers']) and s['error']==''"
echo "         structure (account, device): $(structure)"
want "the structure is a newer one, VR is off" phone "s['schema']>${was%% *} and s['machine']>${was##* } and s['vr']==[False]"
echo "== the earlier PC goes on, then the new app"
pc play "$film" 1234; pc fav pc-9; pc set accent blue; pc sync; phone "$ui" testPhoneSyncsNow; phone_state
want "the phone follows" phone "pos(film)==1234 and 'pc-9' in s['favorites'] and s['accent']=='blue' and s['error']==''"
phone "$ui" testPhoneWatchesAndLeaves; pc sync
want "the earlier PC knows what the new app played" pc "any(h['position']>5 and 'H264' in h['path'] for h in s['history'])"
want "and has everything of its own" pc "pos(film)==1234 and s['folders']==[r'D:\\Films'] and s['bluray'] and len(s['servers'])==2 and s['theme']=='dark'"
"$work/old" -data "$work/pc" -folder "$folder" clean 2>/dev/null
[ $bad = 0 ] && echo "all right" || echo "WRONG"; exit $bad

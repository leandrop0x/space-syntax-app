#!/bin/zsh
# Build a real study fixture for the atlas / thumbnail / memory tests.
#
# These tests need an actual engine payload -- they exist because the atlas and
# the thumbnail each shipped twice without ever being executed once. The fixture
# lives in a scratch directory the OS may clean, so this rebuilds it.
#
#   tools/make-atlas-fixture.sh            # ~5k segments, quick
#   tools/make-atlas-fixture.sh big        # ~33k segments, 6 radii
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
CELLS=~/Dropbox/LRP48GBMiniWorking/ss-extracts/cells
[ -d "$CELLS" ] || { echo "no cells at $CELLS"; exit 1; }

if [ "$1" = "big" ]; then
  DIR=/tmp/ssatlas/big; R=5000; STUDY=2500; RADII="400,800,1200,2000,5000"; RN="--rn"
else
  DIR=/tmp/ssatlas;     R=1200; STUDY=1200; RADII="400,800,1200";           RN=""
fi
mkdir -p "$DIR"

LAT=14.42 LON=121.02 RADIUS=$R OUT="$DIR/extract.json" python3 - <<'PY'
import gzip, json, math, os
lat=float(os.environ['LAT']); lon=float(os.environ['LON']); r=float(os.environ['RADIUS'])
base=os.path.expanduser('~/Dropbox/LRP48GBMiniWorking/ss-extracts/cells')
step=0.05
dLat=r/110600.0; dLon=r/(111320.0*math.cos(math.radians(lat)))
nodes={}; ways={}
for la in range(math.floor((lat-dLat)/step), math.floor((lat+dLat)/step)+1):
    for lo in range(math.floor((lon-dLon)/step), math.floor((lon+dLon)/step)+1):
        p=os.path.join(base, f"c{round(la*step*100)}_{round(lo*step*100)}.json.gz")
        if not os.path.exists(p): continue
        with gzip.open(p) as f: v=json.load(f)
        for n in v['nodes']: nodes[n['id']]=n
        for w in v['ways']:  ways[w['id']]=w
json.dump({'nodes':list(nodes.values()),'ways':list(ways.values()),
           'timestamp':'fixture','source':'static',
           'pin_lat':lat,'pin_lon':lon,'fetch_radius_m':r},
          open(os.environ['OUT'],'w'))
print(f"  extract: {len(nodes)} nodes, {len(ways)} ways")
PY

"$ROOT/core/target/release/ss-cli" run --extract "$DIR/extract.json" \
  --lat 14.42 --lon 121.02 --study-m $STUDY --radii $RADII $RN --out "$DIR/out" | tail -2

DIR="$DIR" RADII="$RADII" RN="$RN" python3 - <<'PY'
import json, os
d=os.environ['DIR']
g=json.load(open(f"{d}/out/results_vehicular.geojson"))
segs=[]
for f in g['features']:
    p=dict(f['properties']); p.setdefault('highway','residential')
    segs.append({'coords':f['geometry']['coordinates'],'props':p})
radii=os.environ['RADII'].split(',') + (['n'] if os.environ.get('RN') else [])
n_in=sum(1 for s in segs if s['props'].get('in_study_area'))
json.dump({'segments':segs,'radii':radii,'cleaning':{},
           'counts':{'in_study':n_in},'gates':[]}, open(f"{d}/engine_out.json",'w'))
json.dump({'v':1,'lines':[s['coords'] for s in segs]}, open(f"{d}/raw_network.json",'w'))
json.dump([{'kind':'straighten','lat':14.4205,'lon':121.0198},
           {'kind':'gate','lat':14.4188,'lon':121.0215},
           {'kind':'link','lat':14.4212,'lon':121.0225,'lat2':14.4215,'lon2':121.0231},
           {'kind':'unlink','lat':14.4195,'lon':121.0188},
           {'kind':'extend','lat':14.4220,'lon':121.0205}], open(f"{d}/edits.json",'w'))
print(f"  fixture: {len(segs)} segments, {n_in} in study, radii {radii}")
PY
echo "fixture ready in $DIR"

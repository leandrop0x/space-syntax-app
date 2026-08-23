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
# the cleaning marks the engine recorded, plus dead ends read off the network
import glob
src=f"{d}/out/cleaning_marks.json"
if os.path.exists(src):
    cm=json.load(open(src))
    # dead ends: endpoints appearing exactly once across the cleaned geometry
    from collections import Counter
    ends=Counter()
    for s0 in segs:
        for c in (s0['coords'][0], s0['coords'][-1]):
            ends[(round(c[0],6), round(c[1],6))]+=1
    cm['dead_ends']=[{'lon':k[0],'lat':k[1]} for k,v in ends.items() if v==1]
    cm['junctions']=[{'lon':k[0],'lat':k[1]} for k,v in ends.items() if v>=3]
    cm['v']=2
    json.dump(cm, open(f"{d}/cleaning_marks.json",'w'))
    print(f"  marks: {len(cm['marks'])}, dead ends: {len(cm['dead_ends'])}, junctions: {len(cm['junctions'])}")

json.dump([{'kind':'straighten','lat':14.4205,'lon':121.0198},
           {'kind':'gate','lat':14.4188,'lon':121.0215},
           {'kind':'link','lat':14.4212,'lon':121.0225,'lat2':14.4215,'lon2':121.0231},
           {'kind':'unlink','lat':14.4195,'lon':121.0188},
           {'kind':'extend','lat':14.4220,'lon':121.0205}], open(f"{d}/edits.json",'w'))
print(f"  fixture: {len(segs)} segments, {n_in} in study, radii {radii}")
PY
# satellite tiles, so the dark underlay is actually exercised
DIR="$DIR" python3 - <<'TILES'
import math, os, urllib.request
d=os.environ['DIR']; os.makedirs(f"{d}/tiles", exist_ok=True)
lat, lon, half = 14.42, 121.02, 2600.0
R=6378137.0; HALF=math.pi*R
mx=lambda lo: math.radians(lo)*R
my=lambda la: math.log(math.tan(math.pi/4+math.radians(la)/2))*R
cx, cy = mx(lon), my(lat)
got=0
for z in (15, 16):
    t=2*HALF/(1<<z); n=1<<z
    for x in range(int((cx-half+HALF)//t), int((cx+half+HALF)//t)+1):
        for y in range(int((HALF-(cy+half))//t), int((HALF-(cy-half))//t)+1):
            if not (0<=x<n and 0<=y<n): continue
            p=f"{d}/tiles/{z}-{x}-{y}.jpg"
            if os.path.exists(p): got+=1; continue
            url=(f"https://server.arcgisonline.com/ArcGIS/rest/services/"
                 f"World_Imagery/MapServer/tile/{z}/{y}/{x}")
            try:
                r=urllib.request.Request(url, headers={'User-Agent':'SpaceSyntaxApp-fixture'})
                open(p,'wb').write(urllib.request.urlopen(r, timeout=20).read()); got+=1
            except Exception: pass
print(f"  tiles: {got}")
TILES
echo "fixture ready in $DIR"

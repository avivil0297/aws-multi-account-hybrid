# Generates assets/lovely-logo.svg (pixel heart-controller + LOVELY). Run: python3 assets/mklogo.py assets/lovely-logo.svg
import sys
heart = [
"..XXX...XXX..",
".XXXXX.XXXXX.",
"XXXXXXXXXXXXX",
"XXXXXXXXXXXXX",
"XXXXXXXXXXXXX",
".XXXXXXXXXXX.",
"..XXXXXXXXX..",
"...XXXXXXX...",
"....XXXXX....",
".....XXX.....",
"......X......",
]
font = {
"L":["X....","X....","X....","X....","X....","X....","XXXXX"],
"O":[".XXX.","X...X","X...X","X...X","X...X","X...X",".XXX."],
"V":["X...X","X...X","X...X","X...X",".X.X.",".X.X.","..X.."],
"E":["XXXXX","X....","X....","XXXX.","X....","X....","XXXXX"],
"Y":["X...X","X...X",".X.X.","..X..","..X..","..X..","..X.."],
}
C = dict(bg="#140c2e", red="#ff4d6d", redd="#9e1f3c", ink="#f4f0ff", yel="#ffcc33", blue="#4cc9f0", shadow="#00000080")
px = []  # (x, y, color)
ox, oy = 2, 2
for y,row in enumerate(heart):
    for x,ch in enumerate(row):
        if ch=="X": px.append((ox+x, oy+y, C["red"]))
# darker bottom-right edge for depth
for y,row in enumerate(heart):
    xs=[x for x,ch in enumerate(row) if ch=="X"]
    if xs: px.append((ox+xs[-1], oy+y, C["redd"]))
# controller details: D-pad (left lobe), A/B buttons (right lobe), highlight
for (x,y) in [(3,3),(2,4),(3,4),(4,4),(3,5)]: px.append((ox+x,oy+y,C["bg"]))
px.append((ox+10,oy+4,C["yel"])); px.append((ox+9,oy+5,C["blue"]))
px.append((ox+2,oy+1,C["ink"])); px.append((ox+1,oy+2,C["ink"]))
# wordmark
wx, wy = ox+13+3, oy+2
for i,ch in enumerate("LOVELY"):
    for y,row in enumerate(font[ch]):
        for x,c in enumerate(row):
            if c=="X": px.append((wx+i*6+x, wy+y, C["ink"]))
W, H = wx+6*6-1+2, oy+11+2
S=10
out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W*S} {H*S}" width="{W*S*2}" height="{H*S*2}" shape-rendering="crispEdges">',
       '<title>Lovely - golden image by IT</title>',
       f'<rect width="{W*S}" height="{H*S}" rx="{S}" fill="{C["bg"]}"/>']
# hard shadow (like the site), then pixels: one <path> per color keeps the file small
seen={}
for x,y,c in px: seen[(x,y)]=c
def path(cells, dx=0):
    return "".join(f"M{x*S+dx} {y*S+dx}h{S}v{S}h-{S}z" for (x,y) in sorted(cells))
out.append(f'<path fill="{C["shadow"]}" d="{path(seen.keys(), S//2)}"/>')
for color in dict.fromkeys(seen.values()):
    out.append(f'<path fill="{color}" d="{path([k for k,v in seen.items() if v==color])}"/>')
out.append("</svg>")
open(sys.argv[1],"w").write("\n".join(out)+"\n")

import re, sys, colorsys, pathlib
SKIP = re.compile(r'work_scene|companion|rich_reply|qr_poster|live_face|video_viewer|creator_camera|cash_live|camera|print|pdf|askodox_look\.dart|askodox_paper|shop_cameras|frame_guide|desk_kiosk')
EXACT = {
 'FFFFF6E8':'FF06302F','FFFFFBF3':'FF0A3D3B','FFFFFBF4':'FF0D4A46','FFFFF0DA':'FF125650','FFEBD9BF':'FF2F6457',
 'FF2B1A0B':'FFFDF6E3','FF6B5A47':'FFB9D3CB','FF0F5E63':'FFF0C75E','FFFF8A3D':'FFF0C75E','FF167A4B':'FF3FD08A',
 'FF2B1200':'FF2A1A00','FFCBB896':'FF3E6E64',
}
BG_KEYS = {'backgroundColor','fillColor','indicatorColor','surfaceTintColor','tileColor','selectedTileColor','dropdownColor','barrierColor','overlayColor'}
FG_KEYS = {'foregroundColor','iconColor','textColor','labelColor','checkColor','selectedColor','activeColor','cursorColor','disabledColor','hintColor'}
BG_CTORS = {'BoxDecoration','Container','Material','Card','ColoredBox','Ink','ShapeDecoration','DecoratedBox','AnimatedContainer','CircleAvatar','Chip','ChoiceChip','FilterChip','InputDecoration','Scaffold','AppBar','SliverAppBar','Drawer','BottomAppBar','DropdownButton','PopupMenuButton','Dialog','AlertDialog','InkWell','DataTable'}
FG_CTORS = {'TextStyle','Icon','IconThemeData','BorderSide','Divider','VerticalDivider','CircularProgressIndicator','LinearProgressIndicator','Text','SvgPicture','Image','IconButton','RefreshIndicator'}
def ctor_before(win):
    depth=0
    for i in range(len(win)-1,-1,-1):
        c=win[i]
        if c==')': depth+=1
        elif c=='(':
            if depth==0:
                m=re.search(r'([A-Za-z_][A-Za-z0-9_.]*)\s*$', win[:i])
                return m.group(1).split('.')[-1] if m else ''
            depth-=1
    return ''
def context(src,i):
    c=_context(src,i)
    if c!='unknown': return c
    mm=re.search(r'const\s+(_?[A-Za-z0-9]+)\s*=\s*$', src[max(0,i-60):i])
    if mm:
        n=mm.group(1).lower()
        if re.search(r'night|bg|back|dark|surface|card|panel|page|fill', n): return 'bg'
        if re.search(r'ink|text|muted|fg|label', n): return 'fg'
    # a helper called with (..., background, foreground): a colour followed by the cream / white letters
    after=src[i:i+120]
    m2=re.match(r'Color\(0x[0-9A-Fa-f]{8}\)\s*,\s*(?:const\s+)?(AskodoxLook\.sheet|Colors\.white|const Color\(0xFFFFFFFF\))', after)
    if m2: return 'bg'
    return 'unknown'
def _context(src,i):
    # the argument this colour sits in: walk back to the "," or "(" that starts it (ternaries included)
    depth=0; j=i-1; lo=max(0,i-800)
    while j>=lo:
        c=src[j]
        if c in ')]}': depth+=1
        elif c in '([{':
            if depth==0: break
            depth-=1
        elif c==',' and depth==0: break
        j-=1
    arg=src[j+1:i]
    m=re.match(r'\s*([A-Za-z]+)\s*:', arg)
    if not m: return 'unknown'
    k=m.group(1)
    if k in BG_KEYS: return 'bg'
    if k in FG_KEYS: return 'fg'
    if k=='color':
        if j>=0 and src[j]=='(':
            mm=re.search(r'([A-Za-z_][A-Za-z0-9_.]*)\s*$', src[max(0,j-80):j])
            c=mm.group(1).split('.')[-1] if mm else ''
        else:
            c=ctor_before(src[max(0,i-800):j+1])
        if c=='BoxShadow': return 'keep'
        if c in BG_CTORS: return 'bg'
        if c in FG_CTORS or c=='all': return 'fg'
        return 'unknown'
    return 'unknown'
def hexmap(h, ctx):
    a,rgb=h[:2],h[2:]
    if ctx=='keep': return h
    key='FF'+rgb
    if key in EXACT:
        if ctx=='keep': return h
        # dark letters used as a dark surface stay a (teal) surface
        if ctx=='bg' and key in ('FF2B1A0B','FF6B5A47','FF2B1200'): return a+'125650'
        return a+EXACT[key][2:]
    r,g,b=[int(rgb[i:i+2],16)/255 for i in (0,2,4)]
    hh,l,s=colorsys.rgb_to_hls(r,g,b)
    if s<0.2 or (l>0.85 and s<0.7):
        if l>=0.8:
            if ctx=='fg': out=(0xFD,0xF6,0xE3)
            elif l>=0.97: out=(0x0B,0x45,0x42)
            elif l>=0.9: out=(0x12,0x56,0x50)
            else: out=(0x2F,0x64,0x57)
        elif l<=0.35:
            if ctx=='bg': return h
            out=(0xFD,0xF6,0xE3) if l<=0.2 else (0xB9,0xD3,0xCB)
        else:
            out=(0x2F,0x64,0x57) if ctx=='bg' else (0xB9,0xD3,0xCB)
        return a+'%02X%02X%02X'%out
    if l>0.7:
        if ctx=='fg': return h
        r2,g2,b2=colorsys.hls_to_rgb(hh,0.2,min(s,0.5))
    elif l<0.4:
        if ctx=='bg': return h
        r2,g2,b2=colorsys.hls_to_rgb(hh,0.72,min(s,0.8))
    else: return h
    return a+'%02X%02X%02X'%(round(r2*255),round(g2*255),round(b2*255))
changed=0
for p in pathlib.Path('lib').rglob('*.dart'):
    sp=str(p)
    if SKIP.search(sp): continue
    src=p.read_text(); out=[]; last=0; n=0
    for m in re.finditer(r'Color\(0x([0-9A-Fa-f]{8})\)|AskodoxLook\.sheet\b(?!\d)|Colors\.white\b(?!\d)', src):
        ctx=context(src,m.start())
        tok=m.group(0)
        if tok.startswith('Color('):
            new='Color(0x%s)'%hexmap(m.group(1).upper(),ctx)
        elif ctx=='bg':
            new='AskodoxLook.cardA'
        else: new=tok
        if new!=tok: n+=1
        out.append(src[last:m.start()]); out.append(new); last=m.end()
    out.append(src[last:])
    res=''.join(out)
    if res!=src:
        if 'AskodoxLook.cardA' in res and 'askodox_look.dart' not in res:
            # add import relative
            depth=len(p.parent.relative_to('lib').parts)
            imp="import '%sconfig/theme/askodox_look.dart';\n"%('../'*depth)
            res=re.sub(r"^(import [^\n]+\n)", imp+r"\1", res, count=1, flags=re.M)
        p.write_text(res); changed+=1; print(n, sp)
print('files',changed, file=sys.stderr)

"""Works out every colour of every theme from a few numbers, checks that the text is easy to read, and writes them into both pages.
Run it after changing a theme: python3 tools/themes.py"""
import json, math, os, re, sys
R = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
def lin(l, c, h):
    a, b = c * math.cos(math.radians(h)), c * math.sin(math.radians(h))
    x, y, z = (l + .3963377774 * a + .2158037573 * b) ** 3, (l - .1055613458 * a - .0638541728 * b) ** 3, (l - .0894841775 * a - 1.291485548 * b) ** 3
    return 4.0767416621 * x - 3.3077115913 * y + .2309699292 * z, -1.2684380046 * x + 2.6097574011 * y - .3413193965 * z, -.0041960863 * x - .7034186147 * y + 1.707614701 * z
def ok(l, c, h):
    """Lightness, colourfulness and hue to #rrggbb. Colours a screen can't show get a little greyer until it can."""
    while c > 0 and not all(-.0005 <= v <= 1.0005 for v in lin(l, c, h)): c -= .004
    f = lambda v: 12.92 * v if v <= .0031308 else 1.055 * v ** (1 / 2.4) - .055
    return '#' + ''.join(f'{round(255 * f(min(1, max(0, v)))):02x}' for v in lin(l, max(0, c), h))
def lum(x):
    v = [int(x[i:i + 2], 16) / 255 for i in (1, 3, 5)]; v = [q / 12.92 if q <= .04045 else ((q + .055) / 1.055) ** 2.4 for q in v]; return .2126 * v[0] + .7152 * v[1] + .0722 * v[2]
def contrast(a, b): a, b = sorted((lum(a), lum(b))); return (b + .05) / (a + .05)
def dark(h, c, main, mint):
    k = {n: ok(l, c * m, h) for n, l, m in (('bg', .2, 1), ('card', .27, 1.15), ('sheet', .245, 1.1), ('bar', .23, 1.05), ('fg', .955, .35), ('dim', .765, .9), ('press', .36, 1.3), ('edge', .48, 1.5), ('track', .43, 1.4), ('off', .58, 1.2))}
    return {**k, 'main': ok(*main), 'on': '#ffffff', 'mint': ok(*mint), 'sw': ok(min(.62, main[0] + .1), main[1], main[2]), 'line': '#ffffff17', 'warn': '#5a2630', 'onwarn': '#ffffff', 'rec': '#a5333f', 'red': '#ff938f', 'drag': ok(.36, main[1] * .6, main[2]), 'color-scheme': 'dark'}
def light(h, c, main, mint):
    k = {n: ok(l, c * m, h) for n, l, m in (('bg', .955, 1), ('card', .995, .2), ('sheet', .995, .2), ('bar', .99, .3), ('fg', .23, 1), ('dim', .46, 1.6), ('press', .9, 1.5), ('edge', .73, 1.8), ('track', .82, 1.6), ('off', .67, 1.4))}
    return {**k, 'main': ok(*main), 'on': '#ffffff', 'mint': ok(*mint), 'sw': ok(.58, main[1], main[2]), 'line': '#00000014', 'warn': '#fbdcd9', 'onwarn': '#5c1712', 'rec': '#b3352d', 'red': '#b3261e', 'drag': ok(.88, main[1] * .5, main[2]), 'color-scheme': 'light'}
# id, name, group, then either how to make it, or None for the ones drawn by hand in the page
T = [('forest', 'Dark', '', None), ('light', 'Light', '', None),
 ('midnight', 'Midnight', 'Dark', None), ('ocean', 'Ocean', 'Dark', dark(215, .03, (.48, .09, 225), (.85, .1, 195))), ('ice', 'Ice', 'Dark', dark(235, .022, (.49, .08, 240), (.93, .045, 215))), ('slate', 'Slate', 'Dark', dark(250, .012, (.46, .035, 250), (.85, .045, 240))),
 ('jungle', 'Jungle', 'Dark', dark(145, .025, (.46, .115, 143), (.88, .17, 125))), ('aurora', 'Aurora', 'Dark', dark(255, .03, (.47, .1, 168), (.84, .12, 325))),
 ('grape', 'Grape', 'Dark', None), ('galaxy', 'Galaxy', 'Dark', dark(283, .045, (.46, .18, 290), (.85, .11, 350))), ('neon', 'Neon', 'Dark', dark(295, .02, (.52, .23, 345), (.89, .15, 195))), ('arcade', 'Arcade', 'Dark', dark(272, .035, (.47, .2, 265), (.91, .17, 102))),
 ('rose', 'Rose', 'Dark', dark(355, .02, (.51, .16, 0), (.86, .085, 355))), ('volcano', 'Volcano', 'Dark', dark(20, .008, (.5, .19, 28), (.84, .14, 55))), ('ember', 'Ember', 'Dark', None), ('sunset', 'Sunset', 'Dark', dark(325, .03, (.53, .17, 32), (.87, .13, 78))),
 ('gold', 'Gold', 'Dark', dark(90, .012, (.47, .09, 82), (.88, .14, 92))), ('coffee', 'Coffee', 'Dark', dark(55, .022, (.45, .065, 55), (.86, .065, 72))), ('black', 'Black', 'Dark', None),
 ('sky', 'Sky', 'Light', light(235, .014, (.5, .14, 250), (.47, .13, 250))), ('mint', 'Mint', 'Light', light(170, .014, (.47, .085, 180), (.45, .08, 180))), ('lilac', 'Lilac', 'Light', light(300, .014, (.49, .17, 298), (.47, .17, 298))), ('blossom', 'Blossom', 'Light', light(350, .014, (.52, .18, 358), (.49, .17, 358))), ('peach', 'Peach', 'Light', light(50, .016, (.52, .15, 38), (.49, .14, 38))), ('lemon', 'Lemon', 'Light', light(100, .026, (.47, .09, 88), (.45, .085, 88))),
 ('christmas', 'Christmas', 'Seasons', None), ('halloween', 'Halloween', 'Seasons', dark(305, .035, (.54, .155, 47), (.84, .15, 62))), ('newyear', 'New Year', 'Seasons', dark(268, .045, (.45, .12, 268), (.89, .13, 92))), ('easter', 'Easter', 'Seasons', light(105, .03, (.49, .16, 305), (.46, .16, 305)))]
def main():
    p = os.path.join(R, 'server-pc', 'Server', 'page.html'); s = open(p, encoding='utf8').read(); bad = []
    s = re.sub(r'/\* Made by tools/themes\.py \*/.*?/\* End \*/\n', '', s, flags=re.S); css, js = '', []
    for id, name, group, v in T:
        if v: css += f':root[data-theme={id}]{{' + ';'.join((k if k == 'color-scheme' else '--' + k) + ':' + x for k, x in v.items()) + '}\n'
        else:
            m = re.search(rf':root{"" if id == "forest" else chr(92) + "[data-theme=" + id + chr(92) + "]"}\{{(--bg:[^}}]*)\}}', s); v = dict(q.split(':') for q in m[1].replace('--', '').split(';'))
        for a, b, need in (('fg', 'bg', 7), ('fg', 'card', 7), ('dim', 'bg', 4.5), ('dim', 'card', 4.5), ('dim', 'sheet', 4.5), ('on', 'main', 4.5), ('mint', 'card', 4.5), ('mint', 'bar', 4.5), ('red', 'card', 4.5), ('onwarn', 'warn', 4.5), ('on', 'rec', 4.5), ('sw', 'card', 1.8)):
            if contrast(v[a], v[b]) < need: bad.append(f'{name}: {a} on {b} is {contrast(v[a], v[b]):.2f}, needs {need}')
        js.append([id, name, group, v['bg'], v['card'], v['main'], v['mint'], 1 if v['color-scheme'] == 'light' else 0])
    if bad: print('\n'.join(bad)); return 1
    s = re.sub(r'const TH=\[.*?\]\];', lambda m: 'const TH=' + json.dumps(js, separators=(',', ':')) + ';', s, count=1); i = s.index(':root[data-theme=light]{--bg'); i = s.index('\n', i) + 1
    s = s[:i] + '/* Made by tools/themes.py */\n' + css + '/* End */\n' + s[i:]
    for q in (p, os.path.join(R, 'main-pc', 'files', 'page.html')): open(q, 'w', encoding='utf8', newline='').write(s)
    print(len(T), 'themes, all easy to read'); return 0
if __name__ == '__main__': sys.exit(main())
